//! The host interface.
//!
//! CLAUDE.md rule 2: the core VM crate has no host dependencies. Everything the
//! VM needs from the outside world — console output, loading a Lisp source file,
//! and (later) the clock, storage and the display protocol — arrives from
//! whatever is hosting it. `quokka` is a host over `std`; `quokka-wasm` is
//! one over the browser.
//!
//! # Requests, not calls
//!
//! The obvious host interface is a trait the VM calls: `host.read_source(name)`
//! returns the text and the program carries on. It works natively and cannot
//! work in a browser, where reading storage or the network finishes *later*,
//! in a callback, and a VM that waited for it would freeze the tab — which is
//! precisely what rule 4 forbids.
//!
//! So the VM does not call its host. A program that wants something leaves a
//! **request** in the heap, in the [`Register::Request`] register, and the
//! machine stops with [`Status::Blocked`]. The host reads it with [`pending`],
//! does the work however suits it, writes the answer back with [`complete`],
//! and runs the next slice. The machine picks the answer up and carries on as
//! if the primitive had simply returned it.
//!
//! This is the **completion-queue** shape — io_uring's submission and
//! completion rings, Windows' I/O completion ports, the *proactor* pattern —
//! and in operating-system terms it is a **blocking system call**: a process
//! traps to the kernel, sleeps, and is woken with the result. Here the
//! computation is the process and the host is the kernel. Two alternatives were
//! turned down, and #35 has the table: Rust `async`, whose futures are state on
//! the Rust side that no image could save, and callbacks, which can no more be
//! saved and which call into the VM from outside a slice.
//!
//! What the shape buys:
//!
//! - **The VM never waits inside a step.** A native host answers before the
//!   next slice; a browser host answers when a Promise resolves. Same protocol.
//! - **A pending request is heap data**, so an image saved while waiting
//!   reloads still waiting, and the new host just sees the request.
//! - **Determinism survives.** The computation is suspended until the reply
//!   arrives, so it cannot observe how long it waited.
//! - **It generalises.** In phase 3, *blocked* becomes *parked*: the scheduler
//!   runs another process instead of returning to the host.
//!
//! # The trait is for hosts that can answer at once
//!
//! [`Host`] stays, for native hosts and the WASI tests, which can answer a
//! request synchronously: [`serve`] reads the pending request, asks the trait,
//! and completes it. A browser host does not implement it — it calls
//! [`pending`] and [`complete`] itself, around a Promise.
//!
//! [`Register::Request`]: crate::heap::Register::Request
//! [`Status::Blocked`]: crate::slice::Status::Blocked

use core::fmt;

use crate::heap::{Heap, Mutation};
use crate::value::Value;

/// Why a host operation failed.
///
/// Deliberately coarse: the VM turns these into Lisp conditions, and the host
/// has no business describing its own errors in detail to the core.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HostError {
    /// The named resource does not exist on this host.
    NotFound(String),
    /// The host refused the operation (permissions, sandbox, quota).
    Denied(String),
    /// Anything else the host wants to report.
    Other(String),
}

impl fmt::Display for HostError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            HostError::NotFound(what) => write!(f, "not found: {what}"),
            HostError::Denied(why) => write!(f, "denied: {why}"),
            HostError::Other(why) => write!(f, "{why}"),
        }
    }
}

/// A host that can answer requests at once.
///
/// Called by [`serve`] *between* slices, never from inside one — so an
/// implementation may take as long as it likes without breaking rule 4, though
/// the person at the keyboard will notice.
pub trait Host {
    /// Write a string to the host's console or dev-console transcript.
    ///
    /// The host's own output, and since #46 Lisp's too: a write to
    /// `*standard-output*` arrives here as a [`Request::WriteConsole`].
    fn write_stdout(&mut self, s: &str);

    /// Write a string to wherever the host keeps what is said *about* a
    /// program and not by it: warnings, and the line that says a thread
    /// ended. A write to `*error-output*` arrives here as a
    /// [`Request::WriteError`] (#110).
    ///
    /// By default it goes where output goes, which is right for a host
    /// with one transcript. The terminal sends it to standard error, so
    /// that a program's output can be piped without it.
    fn write_stderr(&mut self, s: &str) {
        self.write_stdout(s);
    }

    /// Answer a [`Request::ReadSource`].
    ///
    /// Natively this is `std::fs`; under WASI it is the WASI filesystem.
    fn read_source(&mut self, name: &str) -> Result<String, HostError>;

    /// Answer a [`Request::WriteSource`]: make TEXT the whole of the Lisp
    /// source file NAME, or say why not (#330).
    ///
    /// By default it is refused. Reading is asked of every host, since a
    /// world is built from files; writing is for a host that was told where
    /// a world may, and one that was not told must not guess.
    fn write_source(&mut self, name: &str, text: &str) -> Result<(), HostError> {
        let _ = text;
        Err(HostError::Denied(format!(
            "{name}: this world may write no files"
        )))
    }

    /// Answer a [`Request::ReadConsole`]: the next line from whoever is at
    /// the console, with its newline, after showing PROMPT; `None` at the
    /// end of the input (#131).
    ///
    /// By default there is nobody there, so the answer is the end of the
    /// input: a host with no console, a test or the browser page, needs to
    /// do nothing, and a world reading from it meets end of file.
    fn read_line(&mut self, prompt: &str) -> Option<String> {
        let _ = prompt;
        None
    }

    /// Answer a [`Request::Display`]: show a message of the display
    /// protocol (`docs/display.md`). By default there is no screen, and the
    /// message goes nowhere.
    fn display(&mut self, message: &str) {
        let _ = message;
    }

    /// Answer a [`Request::AwaitEvent`]: the next event, or `None` if there
    /// will never be one. By default there is nobody to make one.
    fn await_event(&mut self) -> Option<String> {
        None
    }

    /// Answer a [`Request::CurrentTime`]: the time, in milliseconds since
    /// the Unix epoch (#147). By default there is no clock, and it is
    /// always the epoch.
    ///
    /// This is the only way the time reaches a world. The machine has no
    /// clock and never will: the core builds for a target that has none
    /// (rule 2); the same image run for the same steps must give the same
    /// result (the fixpoint and every step count rest on it); and a world
    /// saved mid-computation and loaded next week must not hold a stale
    /// time. So the time is an answer the host gives, like a file's text.
    fn now(&mut self) -> u64 {
        0
    }

    /// Wait until the time, in [`Self::now`]'s milliseconds, is DEADLINE:
    /// what the driver does when every process is waiting and the first to
    /// be able to go on is one sleeping on a [`Request::Timer`]. By default
    /// it returns at once, so a host with no clock lets a sleeping process
    /// go on as soon as nothing else can run, which is what a test wants.
    fn sleep_until(&mut self, deadline: u64) {
        let _ = deadline;
    }

    /// Answer a [`Request::Journal`]: keep ENTRY at the end of the world's
    /// journal of KIND, `definitions` or `data` (#209). By default there is
    /// no journal and it goes nowhere: a host whose worlds are saved only
    /// when asked, as the terminal's are with `:save`.
    fn journal(&mut self, kind: &str, entry: &str) {
        let _ = (kind, entry);
    }

    /// Answer a [`Request::JournalEntries`]: every entry of the journal of
    /// KIND written since the last checkpoint, oldest first. By default
    /// there are none.
    fn journal_entries(&mut self, kind: &str) -> Vec<String> {
        let _ = kind;
        Vec::new()
    }

    // Note: there is deliberately no `should_yield` method here.
    //
    // Rule 4 says the VM must be able to yield, and something has to decide when
    // a slice ends. Three shapes were considered: the VM polling the host, the
    // host setting a wall-clock deadline the VM watches, or the caller passing a
    // step budget. The budget won — see the module docs on `crate::slice` for
    // the reasoning. It needs nothing from the host. The clock above is for
    // what a program asks, never for when a slice ends.
}

/// A host that discards output and has no files. Useful in unit tests.
#[derive(Debug, Default)]
pub struct NullHost {
    /// Everything written to stdout, kept so tests can assert on it.
    pub output: String,
}

impl Host for NullHost {
    fn write_stdout(&mut self, s: &str) {
        self.output.push_str(s);
    }

    fn read_source(&mut self, name: &str) -> Result<String, HostError> {
        Err(HostError::NotFound(name.to_string()))
    }
}

/// The layout of a request record: what [`Register::Request`] holds.
///
/// An ordinary vector, because no Lisp code ever holds a reference to one —
/// it lives only in the register, so it cannot be mistaken for a vector the
/// program made. (Chapter 20 is the story of what happened when a type *was*
/// shared between two purposes that could meet.) Its kind and states are
/// symbols rather than numbers so that a request prints as something a person
/// can read, which matters in a debugger and will matter more to phase 3's
/// scheduler, written in Lisp.
///
/// [`Register::Request`]: crate::heap::Register::Request
pub mod request {
    /// Which primitive asked: its name, as a symbol. `%READ-SOURCE`.
    pub const KIND: usize = 0;
    /// What it asked about — the file's name.
    pub const ARGUMENT: usize = 1;
    /// `t` if the call was in tail position, so the answer must be *returned*
    /// rather than pushed. The machine would otherwise have forgotten by the
    /// time the answer arrives.
    pub const TAIL: usize = 2;
    /// One of [`WAITING`], [`REPLIED`], [`FAILED`].
    pub const STATE: usize = 3;
    /// The answer, or the condition to signal, once there is one.
    pub const REPLY: usize = 4;
    /// How many slots.
    pub const SLOTS: usize = 5;

    /// The host has not answered.
    pub const WAITING: &str = "%WAITING";
    /// The host answered; the reply is a value to hand to the program.
    pub const REPLIED: &str = "%REPLIED";
    /// The host could not; the reply is a condition to signal.
    pub const FAILED: &str = "%FAILED";

    /// The kinds of request whose argument is a string, every one
    /// `decode` reads but `%TIMER`, `%AWAIT-EVENT` and `%CURRENT-TIME`.
    /// `Heap::verify` refuses a waiting request of any kind `decode` cannot
    /// read (#246), since no host would ever be shown it; a new kind joins
    /// this list and `decode` together.
    pub const TAKES_A_STRING: &[&str] = &[
        "%READ-SOURCE",
        "%WRITE-CONSOLE",
        "%WRITE-ERROR-CONSOLE",
        "%READ-CONSOLE",
        "%DISPLAY",
        "%JOURNAL",
        "%JOURNAL-ENTRIES",
        "%WRITE-SOURCE",
    ];
}

/// What a program can ask its host for.
///
/// A file host, the clock, the network and the display protocol will each
/// add some, and each will be a request rather than a call.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Request {
    /// The text of a Lisp source file. Made by `%read-source`.
    ReadSource(String),
    /// Text for the console. Made by `%write-console`, which is what
    /// `*standard-output*` writes with (#46). Answered with an empty string.
    WriteConsole(String),
    /// Text for the host's error output. Made by `%write-error-console`,
    /// which is what `*error-output*` writes to.
    WriteError(String),
    /// A line from the console, the argument being the prompt to show. Made
    /// by `%read-console`, which is what the console input stream refills
    /// itself with (#131). Answered with [`complete_line`].
    ReadConsole(String),
    /// A message of the display protocol, an S-expression as text. Made by
    /// `%display` (#137, `docs/display.md`). Answered with an empty string.
    Display(String),
    /// The next event the person makes. Made by `%await-event` (#137).
    /// Answered with the event as text, or with nothing ([`complete_line`]'s
    /// `None`) by a host that will never have one; a host with a screen may
    /// leave it waiting, and answer the others ([`waiting`], [`answer`]).
    AwaitEvent,
    /// The time, in milliseconds since the Unix epoch. Made by
    /// `%current-time` (#147). Answered with the number as text.
    CurrentTime,
    /// Wake the process when the time, in [`Request::CurrentTime`]'s
    /// milliseconds, is the deadline given. Made by `%process-park` with a
    /// deadline: what `sleep` and every wait with a `:timeout` come to.
    /// Answered with an empty string once the time has come, and not
    /// before ([`next_due`]); a process woken first gives it up, and the
    /// host finds it answered (`host::withdraw`).
    Timer(u64),
    /// An entry for one of the world's journals: its kind, `definitions` or
    /// `data`, and its text. Made by `%journal` (#209). Answered with an
    /// empty string.
    Journal(String, String),
    /// Every entry of a journal since the last checkpoint. Made by
    /// `%journal-entries` with the kind. Answered with each entry as its
    /// length in characters, a colon and itself, one after another
    /// ([`encode_entries`]).
    JournalEntries(String),
    /// A Lisp source file to write: its name, and all of its text. Made by
    /// `%write-source` (#330). Answered with an empty string once the file
    /// is written.
    WriteSource(String, String),
}

/// ENTRIES as `%journal-entries` answers them: each its length in
/// characters, a colon, and itself. A length, rather than a separator,
/// because an entry is any text, a definition's source included.
pub fn encode_entries(entries: &[String]) -> String {
    let mut out = String::new();
    for entry in entries {
        out.push_str(&entry.chars().count().to_string());
        out.push(':');
        out.push_str(entry);
    }
    out
}

/// Make a waiting request record. Called by the VM when it intercepts a
/// primitive that needs the host.
pub(crate) fn make_request<'h>(
    mc: &mut Mutation<'h>,
    kind: &str,
    argument: Value<'h>,
    tail: bool,
) -> Value<'h> {
    let record = mc.alloc(crate::heap::ObjectType::Vector, request::SLOTS);
    let kind = mc.intern(kind);
    let waiting = mc.intern(request::WAITING);
    mc.set_slot(record, request::KIND, kind);
    mc.set_slot(record, request::ARGUMENT, argument);
    mc.set_slot(
        record,
        request::TAIL,
        if tail { Value::T } else { Value::NIL },
    );
    mc.set_slot(record, request::STATE, waiting);
    mc.set_slot(record, request::REPLY, Value::NIL);
    record
}

/// The request the machine is waiting on, if any.
///
/// `None` when nothing is pending — including when the host has answered and
/// the machine simply has not run since to collect the answer.
pub fn pending(heap: &mut Heap) -> Option<Request> {
    heap.mutate(|mc| {
        // The running process's, or a parked one's (#34).
        let record = crate::process::waiting_request(mc)?;
        decode(mc, record)
    })
}

/// What the request RECORD asks for.
fn decode<'h>(mc: &Mutation<'h>, record: Value<'h>) -> Option<Request> {
    let kind = mc.slot(record, request::KIND);
    if mc.symbol_is(kind, "%AWAIT-EVENT") {
        return Some(Request::AwaitEvent);
    }
    if mc.symbol_is(kind, "%CURRENT-TIME") {
        return Some(Request::CurrentTime);
    }
    let argument = mc.slot(record, request::ARGUMENT);
    if mc.symbol_is(kind, "%TIMER") {
        let deadline = argument.as_fixnum().and_then(|n| u64::try_from(n).ok())?;
        return Some(Request::Timer(deadline));
    }
    // Every other kind takes a string, which the machine checked when it
    // made the request; an image could hold anything (rule 10).
    if !(argument.is_object() && mc.header(argument).object_type.is_string()) {
        return None;
    }
    let text = mc.string_to_rust(argument);
    if mc.symbol_is(kind, "%READ-SOURCE") {
        return Some(Request::ReadSource(text));
    }
    if mc.symbol_is(kind, "%WRITE-CONSOLE") {
        return Some(Request::WriteConsole(text));
    }
    if mc.symbol_is(kind, "%WRITE-ERROR-CONSOLE") {
        return Some(Request::WriteError(text));
    }
    if mc.symbol_is(kind, "%READ-CONSOLE") {
        return Some(Request::ReadConsole(text));
    }
    if mc.symbol_is(kind, "%DISPLAY") {
        return Some(Request::Display(text));
    }
    if mc.symbol_is(kind, "%JOURNAL") {
        let (kind, entry) = text.split_once('\n').unwrap_or((text.as_str(), ""));
        return Some(Request::Journal(kind.to_string(), entry.to_string()));
    }
    if mc.symbol_is(kind, "%JOURNAL-ENTRIES") {
        return Some(Request::JournalEntries(text));
    }
    if mc.symbol_is(kind, "%WRITE-SOURCE") {
        let (name, source) = text.split_once('\n').unwrap_or((text.as_str(), ""));
        return Some(Request::WriteSource(name.to_string(), source.to_string()));
    }
    None
}

/// Every request a process is waiting on, in the order [`pending`] would
/// show them: the running process's first, then round the ring (#137).
///
/// [`pending`] shows one request at a time, and a host that answers each as
/// it comes needs no more. A host that may leave one waiting does: the page
/// answers `%await-event` only when the person does something, and in the
/// meantime a background process's `%display` must still be answered, or it
/// would wait behind the event for ever. The list is good until the next
/// slice runs; [`answer`] takes a place in it.
pub fn waiting(heap: &mut Heap) -> Vec<Request> {
    heap.mutate(|mc| {
        waiting_records(mc)
            .into_iter()
            .filter_map(|record| decode(mc, record))
            .collect()
    })
}

fn waiting_records<'h>(mc: &Mutation<'h>) -> Vec<Value<'h>> {
    crate::process::waiting_requests(mc)
        .into_iter()
        .filter(|record| decode(mc, *record).is_some())
        .collect()
}

/// Answer the request at place INDEX in the list [`waiting`] returned:
/// with text, with nothing (`None`, which the program receives as `nil`), or
/// with a failure. Returns whether there was a request there.
pub fn answer(heap: &mut Heap, index: usize, reply: Result<Option<String>, HostError>) -> bool {
    heap.mutate(|mc| {
        let Some(record) = waiting_records(mc).get(index).copied() else {
            return false;
        };
        fill(mc, record, reply);
        true
    })
}

/// Answer RECORD with nothing, if it is a request still waiting: what
/// happens to the request of a process that is told to end (#172). The
/// process comes back from its call with `nil`, as a program comes back
/// from an interrupted system call, and the host no longer sees a request
/// to answer. A request the host has answered already is left as it is, so
/// that the process finds its reply. Dropping the record, in either state,
/// left the process to resume with no value where the reply belonged, one
/// short on its stack.
pub(crate) fn withdraw<'h>(mc: &mut Mutation<'h>, record: Value<'h>) {
    let waiting = record.is_object()
        && mc.header(record).object_type == crate::heap::ObjectType::Vector
        && mc.header(record).slots == request::SLOTS
        && mc.symbol_is(mc.slot(record, request::STATE), request::WAITING);
    if waiting {
        fill(mc, record, Ok(None));
    }
}

/// The main process's `%await-event`, if it is waiting on one: the command
/// loop of the environment, which `%post-event` wakes (#149).
pub(crate) fn mains_event_request<'h>(mc: &Mutation<'h>) -> Option<Value<'h>> {
    let record = match crate::process::main(mc) {
        Some(main) => crate::process::request_of(mc, main)?,
        None => {
            let record = mc.register(crate::heap::Register::Request);
            let waiting = record.is_object()
                && mc.header(record).object_type == crate::heap::ObjectType::Vector
                && mc.header(record).slots == request::SLOTS
                && mc.symbol_is(mc.slot(record, request::STATE), request::WAITING);
            if !waiting {
                return None;
            }
            record
        }
    };
    mc.symbol_is(mc.slot(record, request::KIND), "%AWAIT-EVENT")
        .then_some(record)
}

/// Answer RECORD, a request still waiting, with TEXT, as the host would.
pub(crate) fn answer_with<'h>(mc: &mut Mutation<'h>, record: Value<'h>, text: &str) {
    fill(mc, record, Ok(Some(text.to_string())));
}

/// Write REPLY into the request RECORD.
fn fill<'h>(mc: &mut Mutation<'h>, record: Value<'h>, reply: Result<Option<String>, HostError>) {
    let (state, answer) = match reply {
        Ok(Some(text)) => (request::REPLIED, mc.alloc_string(&text)),
        Ok(None) => (request::REPLIED, Value::NIL),
        Err(e) => {
            let argument = mc.slot(record, request::ARGUMENT);
            let kind = mc.intern("FILE-ERROR");
            let message = mc.alloc_string(&e.to_string());
            (
                request::FAILED,
                crate::condition::make(mc, kind, message, argument),
            )
        }
    };
    let state = mc.intern(state);
    mc.set_slot(record, request::STATE, state);
    mc.set_slot(record, request::REPLY, answer);
}

/// Answer the pending request. Returns whether there was one.
///
/// A success becomes a Lisp value that the program receives as the
/// primitive's result. A failure becomes a condition the program receives as
/// a signal — `file-error` for a file, which is Common Lisp's type for it
/// (CLHS 5.3), so a `handler-case` written for SBCL catches it here too. The
/// condition's data is the file's name, which is what `file-error-pathname`
/// will read.
///
/// The work of building the answer happens here, outside any slice, in the
/// host's own time. That is incidentally kind to rule 9: a large file costs
/// one allocation between slices rather than a long step inside one.
pub fn complete(heap: &mut Heap, reply: Result<String, HostError>) -> bool {
    heap.mutate(|mc| {
        let Some(record) = crate::process::waiting_request(mc) else {
            return false;
        };
        fill(mc, record, reply.map(Some));
        true
    })
}

/// Answer a [`Request::ReadConsole`] with a line, or with `nil` for the end
/// of the input, which is not a failure: a stream meets end of file.
/// Returns whether a request was waiting.
pub fn complete_line(heap: &mut Heap, line: Option<String>) -> bool {
    heap.mutate(|mc| {
        let Some(record) = crate::process::waiting_request(mc) else {
            return false;
        };
        fill(mc, record, Ok(line));
        true
    })
}

/// Every waiting request, in the order [`pending`] shows them: the running
/// process's first, then round the ring.
fn in_order<'h>(mc: &Mutation<'h>) -> Vec<Value<'h>> {
    crate::process::waiting_requests_in_ring_order(mc)
        .into_iter()
        .filter(|record| decode(mc, *record).is_some())
        .collect()
}

/// The first request, in the order [`pending`] shows them, that a host can
/// answer at the time NOW: any request but a [`Request::Timer`] whose time
/// has not come. With its place, for [`reply_in_order`].
pub fn next_due(heap: &mut Heap, now: u64) -> Option<(usize, Request)> {
    heap.mutate(|mc| {
        in_order(mc)
            .into_iter()
            .filter_map(|record| decode(mc, record))
            .enumerate()
            .find(|(_, request)| !matches!(request, Request::Timer(t) if *t > now))
    })
}

/// The timer whose time comes first, with its place in [`next_due`]'s
/// order, if any process is sleeping.
pub fn earliest_timer(heap: &mut Heap) -> Option<(usize, u64)> {
    heap.mutate(|mc| {
        in_order(mc)
            .into_iter()
            .filter_map(|record| decode(mc, record))
            .enumerate()
            .filter_map(|(at, request)| match request {
                Request::Timer(t) => Some((at, t)),
                _ => None,
            })
            .min_by_key(|(_, t)| *t)
    })
}

/// Is the request at place AT in [`next_due`]'s order the main process's,
/// or the only computation's when there are no processes?
pub fn is_mains(heap: &mut Heap, at: usize) -> bool {
    heap.mutate(|mc| {
        let Some(record) = in_order(mc).get(at).copied() else {
            return false;
        };
        match crate::process::main(mc) {
            None => true,
            Some(main) => crate::process::request_of(mc, main) == Some(record),
        }
    })
}

/// Answer the request at place AT in [`next_due`]'s order. Returns whether
/// there was one.
pub fn reply_in_order(
    heap: &mut Heap,
    at: usize,
    reply: Result<Option<String>, HostError>,
) -> bool {
    heap.mutate(|mc| {
        let Some(record) = in_order(mc).get(at).copied() else {
            return false;
        };
        fill(mc, record, reply);
        true
    })
}

/// Answer, through a synchronous [`Host`], the first request that can be
/// answered now ([`next_due`]). Returns whether there was one.
///
/// The whole of what "asynchronous" costs a native host: one call between
/// slices. The protocol permits the answer to come later; this host simply
/// has it now. A timer is answered only once its time has come, so a
/// process that sleeps does not hold up the others; when nothing else can
/// run, [`serve_timer`] waits for it.
pub fn serve(heap: &mut Heap, host: &mut dyn Host) -> bool {
    let now = host.now();
    let Some((at, request)) = next_due(heap, now) else {
        return false;
    };
    serve_request(heap, host, at, request)
}

/// Wait for the first timer's time through HOST, and answer it: for when
/// every process is waiting and the next to go on is one that sleeps.
/// Returns whether any process was sleeping.
pub fn serve_timer(heap: &mut Heap, host: &mut dyn Host) -> bool {
    let Some((at, deadline)) = earliest_timer(heap) else {
        return false;
    };
    host.sleep_until(deadline);
    reply_in_order(heap, at, Ok(Some(String::new())))
}

/// Answer REQUEST, at place AT in [`next_due`]'s order, through HOST.
pub fn serve_request(heap: &mut Heap, host: &mut dyn Host, at: usize, request: Request) -> bool {
    let reply = match request {
        Request::ReadSource(name) => host.read_source(&name),
        Request::WriteConsole(text) => {
            host.write_stdout(&text);
            Ok(String::new())
        }
        Request::WriteError(text) => {
            host.write_stderr(&text);
            Ok(String::new())
        }
        Request::ReadConsole(prompt) => {
            let line = host.read_line(&prompt);
            return reply_in_order(heap, at, Ok(line));
        }
        Request::Display(message) => {
            host.display(&message);
            Ok(String::new())
        }
        Request::AwaitEvent => {
            let event = host.await_event();
            return reply_in_order(heap, at, Ok(event));
        }
        Request::CurrentTime => Ok(host.now().to_string()),
        Request::Timer(_) => Ok(String::new()),
        Request::Journal(kind, entry) => {
            host.journal(&kind, &entry);
            Ok(String::new())
        }
        Request::JournalEntries(kind) => Ok(encode_entries(&host.journal_entries(&kind))),
        Request::WriteSource(name, text) => host.write_source(&name, &text).map(|()| String::new()),
    };
    reply_in_order(heap, at, reply.map(Some))
}
