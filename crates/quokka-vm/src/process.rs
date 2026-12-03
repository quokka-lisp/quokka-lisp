//! Processes (#34, phase 3 step E): several computations in one world, taking
//! turns on one machine.
//!
//! The heap's registers — the operand stack, the frame and mark pointers, the
//! program counter, the function, the environment and the rest — are one
//! computation's. A **process** is a heap object holding a saved set of them,
//! and switching processes stores the running set into the running process's
//! object and loads another's. The registers are then the running process's,
//! cached; `Register::Process` says which one that is, and the processes are
//! a ring, through their `NEXT` slots, which the scheduler walks round.
//!
//! Each process has its own value cells for the special variables it has
//! bound, in its bindings vector (the `Bindings` register, #175); a symbol
//! the process has not bound reads its global value. So a switch exchanges
//! one register, however many bindings either process has open. Until #175
//! the value was in the symbol (#40), and a switch swapped every binding
//! record, out from the innermost and in from the outermost, as Genera's
//! processes did.
//!
//! The object is opaque to Lisp: only these functions read or write it. A
//! program that could write a saved stack pointer could make the machine read
//! outside a stack, which no input may (rule 10); `Heap::verify` checks a
//! saved set as it checks the live one.
//!
//! Scheduling is in the machine (`Vm::step`): round robin, a process running
//! until its slice ends, it yields, it blocks on a host request, or it
//! finishes. What a program does with processes — threads, locks, waiting —
//! is Lisp (`lisp/library/threads.lisp`).

use crate::heap::{Mutation, ObjectType, Register};
use crate::host::request;
use crate::value::Value;

/// Whether the process can run: `ALIVE`, or how it ended.
pub const STATE: usize = 0;
/// The next process in the ring.
pub const NEXT: usize = 1;
/// How it ended: its values as a list, or the machine's error as a string.
pub const RESULT: usize = 2;
/// `t` for the main process, the one each host call runs in.
pub const MAIN: usize = 3;
/// Whatever the library keeps for it: its `thread` object.
pub const DATA: usize = 4;
/// The saved registers, from here on.
pub const ENV: usize = 5;
/// The `Value` register.
pub const VALUE: usize = 6;
/// The `Unwind` register.
pub const UNWIND: usize = 7;
/// The `Values` register.
pub const VALUES: usize = 8;
/// The `Function` register.
pub const FUNCTION: usize = 9;
/// The `Operands` register: the process's own stack.
pub const OPERANDS: usize = 10;
/// The `Request` register: a host request it is waiting on, or `nil`.
pub const REQUEST: usize = 11;
/// The program counter, a fixnum.
pub const PC: usize = 12;
/// The stack pointer, a fixnum.
pub const SP: usize = 13;
/// The frame pointer, a fixnum.
pub const FP: usize = 14;
/// The mark pointer, a fixnum; -1 for no record.
pub const MP: usize = 15;
/// `t` when the process has been told to end and has not yet begun to:
/// `%process-terminate` asks, and the machine acts at the process's next
/// step at which ending is safe (`Vm::step`).
pub const TERMINATE: usize = 16;
/// The `Bindings` register: the process's own value cells for the special
/// variables it has bound (#175, `crate::binding`).
pub const BINDINGS: usize = 17;
/// What the process waits for (#147): the object some other process will
/// name to `%process-wake` when what it waits for may have happened, or
/// `nil` when it waits for nothing.
pub const WAIT: usize = 18;
/// The **wake-up**, kept until the process next parks: `nil`, `t` when
/// another process woke it, or `:deadlock` when the machine found every
/// process parked and woke the main one to say so. A wake-up that arrives
/// before the process has parked is not lost: it makes the next park
/// return at once. This is the *permit* of Java's `LockSupport.park`.
pub const WAKE: usize = 19;
/// `t` while the process is parked: it has nothing to do until it is woken,
/// and the scheduler passes it over.
pub const PARKED: usize = 20;
/// The process's **step allowance** (#223): `nil` for none, a fixnum for
/// the steps it may still run, or `t` once it has run them all. The machine
/// counts it down at each step the process runs (`Vm::step`) and, at zero,
/// tells the process to end as `%process-terminate` does. Only a process's
/// own steps count, so the count does not depend on how the host slices the
/// run, and a world replays the same way on a fast machine and a slow one.
/// Lisp sets an allowance and asks whether it was spent, never how much is
/// left (rule 4 keeps the slice budget from Lisp; this keeps it from this
/// count too). Anything else here is treated as no allowance, so an image
/// cannot make the machine misbehave through it.
pub const ALLOWANCE: usize = 21;
/// How many slots.
pub const SLOTS: usize = 22;

/// Running, or able to run.
pub const ALIVE: i64 = 0;
/// Its function returned; `RESULT` is the list of its values.
pub const FINISHED: i64 = 1;
/// `terminate` unwound it to its base.
pub const TERMINATED: i64 = 2;
/// The machine stopped it with an error of its own (a fault, or a Lisp
/// error with nothing to catch it); `RESULT` is the message.
pub const FAILED: i64 = 3;

/// Is V a process?
pub fn is<'h>(mc: &Mutation<'h>, v: Value<'h>) -> bool {
    v.is_object() && mc.header(v).object_type == ObjectType::Process
}

fn fixnum<'h>(n: i64) -> Value<'h> {
    Value::fixnum(n).expect("a stack index or a state is a fixnum")
}

fn index(v: Value<'_>) -> usize {
    match v.as_fixnum() {
        Some(n) if n >= 0 => n as usize,
        _ => usize::MAX,
    }
}

/// The process that is running, making the ring if there is none yet: the
/// computation in the registers becomes the main process, alone in it.
pub fn current<'h>(mc: &mut Mutation<'h>) -> Value<'h> {
    let running = mc.register(Register::Process);
    if is(mc, running) {
        return running;
    }
    let main = blank(mc);
    mc.set_slot(main, MAIN, Value::T);
    mc.set_slot(main, NEXT, main);
    mc.set_register(Register::Process, main);
    main
}

/// A process object with nothing in it: no stack, alive.
fn blank<'h>(mc: &mut Mutation<'h>) -> Value<'h> {
    let p = mc.alloc(ObjectType::Process, SLOTS);
    for slot in 0..SLOTS {
        mc.set_slot(p, slot, Value::NIL);
    }
    mc.set_slot(p, STATE, fixnum(ALIVE));
    mc.set_slot(p, VALUES, Value::UNBOUND);
    mc.set_slot(p, UNWIND, Value::UNBOUND);
    for slot in [PC, SP, FP] {
        mc.set_slot(p, slot, fixnum(0));
    }
    mc.set_slot(p, MP, fixnum(-1));
    p
}

/// A new process that will run TRAMPOLINE, a compiled function of no
/// arguments, on a stack of its own of STACK slots, put in the ring after
/// the running one. It runs when the scheduler next comes round to it.
///
/// A process made by one with a step allowance gets an allowance of its own,
/// of what its maker has left: a form replayed under an allowance that
/// starts a thread and waits for it would otherwise wait for ever on a
/// thread that loops.
pub fn make<'h>(mc: &mut Mutation<'h>, trampoline: Value<'h>, stack: usize) -> Value<'h> {
    let running = current(mc);
    let p = blank(mc);
    let operands = mc.alloc(ObjectType::Vector, stack);
    mc.set_slot(p, FUNCTION, trampoline);
    mc.set_slot(p, OPERANDS, operands);
    let left = mc.slot(running, ALLOWANCE);
    if left.as_fixnum().is_some() {
        mc.set_slot(p, ALLOWANCE, left);
    }
    let after = mc.slot(running, NEXT);
    mc.set_slot(p, NEXT, after);
    mc.set_slot(running, NEXT, p);
    p
}

/// The main process, if there is a ring.
pub fn main<'h>(mc: &Mutation<'h>) -> Option<Value<'h>> {
    ring(mc)
        .into_iter()
        .find(|p| mc.slot(*p, MAIN) != Value::NIL)
}

/// Every process, the running one first, then round the ring.
pub fn ring<'h>(mc: &Mutation<'h>) -> Vec<Value<'h>> {
    let start = mc.register(Register::Process);
    let mut found = Vec::new();
    if !is(mc, start) {
        return found;
    }
    let mut p = start;
    loop {
        found.push(p);
        p = mc.slot(p, NEXT);
        // `Heap::verify` keeps every `NEXT` a process; the bound is for a
        // ring that does not come back to its start, which no code makes.
        if p == start || !is(mc, p) || found.len() > mc.used_words() {
            return found;
        }
    }
}

/// Is P alive? Whether it can run also depends on its request.
pub fn alive<'h>(mc: &Mutation<'h>, p: Value<'h>) -> bool {
    mc.slot(p, STATE).as_fixnum() == Some(ALIVE)
}

/// The request record P is blocked on, if the host has not answered it.
fn waiting<'h>(mc: &Mutation<'h>, p: Value<'h>) -> Option<Value<'h>> {
    let record = if p == mc.register(Register::Process) {
        mc.register(Register::Request)
    } else {
        mc.slot(p, REQUEST)
    };
    waits(mc, record).then_some(record)
}

/// Is RECORD a request the host has not answered?
fn waits<'h>(mc: &Mutation<'h>, record: Value<'h>) -> bool {
    record.is_object()
        && mc.header(record).object_type == ObjectType::Vector
        && mc.header(record).slots == request::SLOTS
        && mc.symbol_is(mc.slot(record, request::STATE), request::WAITING)
}

/// Can P run now: alive, not waiting for the host, and not parked?
pub fn runnable<'h>(mc: &Mutation<'h>, p: Value<'h>) -> bool {
    alive(mc, p) && waiting(mc, p).is_none() && !parked(mc, p)
}

/// Is P parked, waiting for another process to wake it (#147)? A process
/// that has been woken is not, though it has not run since.
pub fn parked<'h>(mc: &Mutation<'h>, p: Value<'h>) -> bool {
    mc.slot(p, PARKED) != Value::NIL && mc.slot(p, WAKE) == Value::NIL
}

/// The first process after the running one, round the ring, that can run;
/// `None` if no other can. While a stopped computation winds down, only the
/// main process is a candidate ([`main_only`]).
pub fn next_runnable<'h>(mc: &Mutation<'h>) -> Option<Value<'h>> {
    ring(mc)
        .into_iter()
        .skip(1)
        .find(|p| runnable(mc, *p) && counts(mc, *p))
}

/// Whether P takes part in scheduling and is shown to the host now: every
/// process does, except while a stopped computation winds down, when only
/// the main process does (#249). The main process is the one a host's Stop
/// ends, and its cleanups get the whole of `vm::WIND_DOWN`: run round robin
/// with N busy threads, they got one part in N+1 of it. And a background
/// thread's console read, answered while the main process wound down, took
/// a line typed for the next prompt. The other processes have been told to
/// end as well, and run their cleanups once the winding down is over.
fn counts<'h>(mc: &Mutation<'h>, p: Value<'h>) -> bool {
    !mc.main_only() || mc.slot(p, MAIN) != Value::NIL
}

/// Is a stopped computation being wound down, so that only the main
/// process runs and only its requests are answered (#249)? A flag in the
/// heap, set by `vm::begin_winding_down` and cleared by
/// `vm::end_winding_down`, never seen by Lisp.
pub fn main_only(mc: &Mutation<'_>) -> bool {
    mc.main_only()
}

/// Switch to P because the scheduler chose it: it can run, and if it was
/// parked it has been woken, so it is parked no longer. A host's switch to
/// the main process (`focus_main`) is not a choice, and leaves it parked.
pub fn resume<'h>(mc: &mut Mutation<'h>, p: Value<'h>) {
    switch_to(mc, p);
    mc.set_slot(p, PARKED, Value::NIL);
}

/// P begins to wait for OBJECT (#147): any wake-up it had is spent, and from
/// now on a `wake` of OBJECT wakes it. It goes on running, to test whether
/// what it waits for has already happened, and parks if it has not.
/// Waiting begins *before* the test, so that whatever happens after the
/// test cannot be missed.
pub fn wait_for<'h>(mc: &mut Mutation<'h>, p: Value<'h>, object: Value<'h>) {
    mc.set_slot(p, WAIT, object);
    mc.set_slot(p, WAKE, Value::NIL);
}

/// P waits for nothing any more.
pub fn stop_waiting<'h>(mc: &mut Mutation<'h>, p: Value<'h>) {
    mc.set_slot(p, WAIT, Value::NIL);
    mc.set_slot(p, WAKE, Value::NIL);
    mc.set_slot(p, PARKED, Value::NIL);
}

/// Give P a wake-up, if it has none: it runs again if it was parked, and its
/// next park returns at once if it was not. A process sleeping on the host's
/// timer is given up sleeping (`host::withdraw`).
pub fn give_wake_up<'h>(mc: &mut Mutation<'h>, p: Value<'h>, why: Value<'h>) {
    if mc.slot(p, WAKE) == Value::NIL {
        mc.set_slot(p, WAKE, why);
    }
    let record = if p == mc.register(Register::Process) {
        mc.register(Register::Request)
    } else {
        mc.slot(p, REQUEST)
    };
    if waits(mc, record) && mc.symbol_is(mc.slot(record, request::KIND), "%TIMER") {
        crate::host::withdraw(mc, record);
    }
}

/// Wake every process waiting for OBJECT, and answer how many there were.
///
/// A walk of the ring, as choosing the next process to run is: one step
/// whose length grows with the number of processes, not with anything a
/// program can make grow faster. Every waiter is woken and tests again
/// whether what it waits for has happened (a *broadcast*, in the language
/// of condition variables): waking only one is cheaper, but a woken waiter
/// ended before it could act would take the wake-up with it, and the
/// others would wait for ever.
pub fn wake<'h>(mc: &mut Mutation<'h>, object: Value<'h>) -> usize {
    let mut woken = 0;
    for p in ring(mc) {
        if alive(mc, p) && mc.slot(p, WAIT) == object && mc.slot(p, WAIT) != Value::NIL {
            give_wake_up(mc, p, Value::T);
            woken += 1;
        }
    }
    woken
}

/// Tell P to end (#34): at its next step at which that is safe it unwinds
/// to its base. If it was waiting — parked, on a timer, or on any other
/// host request — it is given up waiting, so that it runs again and can.
pub fn tell_to_end<'h>(mc: &mut Mutation<'h>, p: Value<'h>) {
    mc.set_slot(p, TERMINATE, Value::T);
    give_wake_up(mc, p, Value::T);
    if p != mc.register(Register::Process) {
        let record = mc.slot(p, REQUEST);
        crate::host::withdraw(mc, record);
    }
}

/// Is any process waiting for the host?
pub fn host_is_asked(mc: &Mutation<'_>) -> bool {
    waiting_request(mc).is_some()
}

/// A request some process is waiting on, for the host to answer: the
/// running process's first, then the others', round the ring (#34: a
/// process blocked on the host is *parked* while the others run).
pub fn waiting_request<'h>(mc: &Mutation<'h>) -> Option<Value<'h>> {
    if !is(mc, mc.register(Register::Process)) {
        let running = mc.register(Register::Request);
        return waits(mc, running).then_some(running);
    }
    ring(mc)
        .into_iter()
        .filter(|p| counts(mc, *p))
        .find_map(|p| waiting(mc, p))
}

/// Every request a process is waiting on, the running process's first, then
/// round the ring: the order the host answers them in when it can answer
/// any ([`crate::host::next_due`]).
pub fn waiting_requests_in_ring_order<'h>(mc: &Mutation<'h>) -> Vec<Value<'h>> {
    if !is(mc, mc.register(Register::Process)) {
        let running = mc.register(Register::Request);
        return if waits(mc, running) {
            vec![running]
        } else {
            Vec::new()
        };
    }
    ring(mc)
        .into_iter()
        .filter(|p| counts(mc, *p))
        .filter_map(|p| waiting(mc, p))
        .collect()
}

/// The request P is waiting on, if the host has not answered it.
pub fn request_of<'h>(mc: &Mutation<'h>, p: Value<'h>) -> Option<Value<'h>> {
    waiting(mc, p)
}

/// Can some process run now? With no processes, whether the one computation
/// is not waiting on the host.
pub fn can_run(mc: &Mutation<'_>) -> bool {
    if !is(mc, mc.register(Register::Process)) {
        return !waits(mc, mc.register(Register::Request));
    }
    ring(mc)
        .into_iter()
        .any(|p| runnable(mc, p) && counts(mc, p))
}

/// Every request a process is waiting on: the main process's first, then
/// the others', round the ring (#137, `host::waiting`). The main one first,
/// because a host hands the first event request it finds the next event,
/// and the environment's command loop is the main process's.
pub fn waiting_requests<'h>(mc: &Mutation<'h>) -> Vec<Value<'h>> {
    if !is(mc, mc.register(Register::Process)) {
        let running = mc.register(Register::Request);
        return if waits(mc, running) {
            vec![running]
        } else {
            Vec::new()
        };
    }
    let mut processes = ring(mc);
    if let Some(at) = processes
        .iter()
        .position(|p| mc.slot(*p, MAIN) != Value::NIL)
    {
        let main = processes.remove(at);
        processes.insert(0, main);
    }
    processes
        .into_iter()
        .filter(|p| counts(mc, *p))
        .filter_map(|p| waiting(mc, p))
        .collect()
}

/// Make P the running process, if it is not already: the running one's
/// registers stored, P's loaded. Its special bindings come with them, in
/// its bindings vector (#175): a switch costs the same however many
/// bindings either process has open.
pub fn switch_to<'h>(mc: &mut Mutation<'h>, p: Value<'h>) {
    let running = mc.register(Register::Process);
    if running == p || !is(mc, running) || !is(mc, p) {
        return;
    }
    save(mc, running);
    load(mc, p);
    mc.set_register(Register::Process, p);
}

/// Make the main process the running one: what a host call runs in.
pub fn focus_main(mc: &mut Mutation<'_>) {
    if let Some(main) = main(mc) {
        switch_to(mc, main);
    }
}

/// The registers into P.
fn save<'h>(mc: &mut Mutation<'h>, p: Value<'h>) {
    let registers = [
        (ENV, mc.register(Register::Env)),
        (VALUE, mc.register(Register::Value)),
        (UNWIND, mc.register(Register::Unwind)),
        (VALUES, mc.register(Register::Values)),
        (FUNCTION, mc.register(Register::Function)),
        (OPERANDS, mc.register(Register::Operands)),
        (REQUEST, mc.register(Register::Request)),
        (BINDINGS, mc.register(Register::Bindings)),
        (PC, fixnum(mc.pc() as i64)),
        (SP, fixnum(mc.sp() as i64)),
        (FP, fixnum(mc.fp() as i64)),
        (
            MP,
            fixnum(if mc.mp() == usize::MAX {
                -1
            } else {
                mc.mp() as i64
            }),
        ),
    ];
    for (slot, v) in registers {
        mc.set_slot(p, slot, v);
    }
}

/// P's saved registers into the machine.
fn load<'h>(mc: &mut Mutation<'h>, p: Value<'h>) {
    for (slot, register) in [
        (ENV, Register::Env),
        (VALUE, Register::Value),
        (UNWIND, Register::Unwind),
        (VALUES, Register::Values),
        (FUNCTION, Register::Function),
        (OPERANDS, Register::Operands),
        (REQUEST, Register::Request),
        (BINDINGS, Register::Bindings),
    ] {
        let v = mc.slot(p, slot);
        mc.set_register(register, v);
    }
    let pc = index(mc.slot(p, PC));
    let sp = index(mc.slot(p, SP));
    let fp = index(mc.slot(p, FP));
    let mp = index(mc.slot(p, MP));
    mc.set_pc(if pc == usize::MAX { 0 } else { pc });
    mc.set_sp(if sp == usize::MAX { 0 } else { sp });
    mc.set_fp(if fp == usize::MAX { 0 } else { fp });
    mc.set_mp(mp);
}

/// Take P, which has ended and is not running, out of the ring: a process
/// that has ended is kept by whoever holds it, to ask how it ended, and
/// not by the scheduler, which would otherwise walk past every one ever
/// made. Its `NEXT` is itself, so it is still a ring of one, as
/// `Heap::verify` wants every process's `NEXT` to be a process.
pub fn unlink<'h>(mc: &mut Mutation<'h>, p: Value<'h>) {
    if p == mc.register(Register::Process) || alive(mc, p) {
        return;
    }
    let after = mc.slot(p, NEXT);
    if let Some(before) = ring(mc).into_iter().find(|q| mc.slot(*q, NEXT) == p) {
        mc.set_slot(before, NEXT, after);
    }
    mc.set_slot(p, NEXT, p);
}

/// The running process, which is not the main one, has ended in STATE
/// with RESULT: say so, and let go of its stack.
pub fn end<'h>(mc: &mut Mutation<'h>, state: i64, result: Value<'h>) {
    let p = mc.register(Register::Process);
    if !is(mc, p) {
        return;
    }
    mc.set_slot(p, STATE, fixnum(state));
    mc.set_slot(p, RESULT, result);
    mc.set_register(Register::Request, Value::NIL);
    mc.set_register(Register::Unwind, Value::UNBOUND);
    mc.set_register(Register::Operands, Value::NIL);
    // What it was running is let go with its stack: a thread kept for its
    // result must not keep its last environment and function alive too.
    mc.set_register(Register::Env, Value::NIL);
    mc.set_register(Register::Function, Value::NIL);
    mc.set_register(Register::Value, Value::NIL);
    mc.set_register(Register::Values, Value::UNBOUND);
    mc.set_register(Register::Bindings, Value::NIL);
    mc.set_sp(0);
    mc.set_fp(0);
    mc.set_mp(usize::MAX);
}
