# Processes

Phase 3, step E (#34). A world runs several computations at once, taking
turns on one machine: a program can run a game loop beside the listener,
a background job beside the debugger. The book's chapters 90 and 91 tell the
story; this file records the decisions, which are also on #34.

## What a process is

A **process** is a heap object (`ObjectType::Process`, `crate::process`)
holding a saved set of the machine's registers: environment, value, values,
unwind, function, operand stack, host request, and the program counter and
the stack, frame and mark pointers. The heap's registers are the running
process's, cached; `Register::Process` says which that is. The processes
are a ring through their `NEXT` slots. A switch stores the running set into
its process and loads the next one's.

The type is opaque to Lisp: only the primitives read or write it. A program
that could write a saved stack pointer could make the machine index outside
a stack (rule 10). `Heap::verify` checks every saved set as it checks the
live one, and that the ring is made of processes. Image format 10.

A process has a state: alive, or finished (its values kept), terminated, or
failed (the machine's error kept as text). A process that has ended is
taken out of the ring (`process::unlink`); whoever holds it can still ask
how it ended.

## Special bindings

**Each process has its own value cell for a special variable it binds**
(#175, decided 28 Nov 2026), as SBCL's threads have their thread-local
storage. A special variable has its global value in its symbol, and in every
process that has bound it a cell of that process's own
(`crate::binding`):

- A symbol bound dynamically for the first time gets an **index**, the same
  in every process, from a counter the heap keeps (`symbol::CELL`, a slot
  every symbol has; `nil` for a symbol never bound, which then costs
  nothing).
- Each process has a **bindings vector**, one cell per index, in the
  register `Bindings`, saved and loaded with the others. A cell holds the
  process's value, or `NO_CELL` when the process has not bound the symbol
  and sees the global value. `NO_CELL` is not `UNBOUND`: after
  `(let ((*x* 1)) (makunbound '*x*) ...)` the process's `*x*` is unbound,
  and the global value must not show through.
- **Reading** is one indirection more than before: the index, the cell, and
  the symbol's own value only if the cell is empty. **Binding** writes the
  cell, growing the vector by doubling if it is short, and the binding's
  record keeps what the cell held; unbinding puts it back.
- A new thread starts with an empty vector, so it sees global values, not
  its creator's bindings, as in SBCL.

**A switch changes one register** and touches no binding, so it costs the
same however many are open, which is what rule 9 asks of a step.

**An index is given back when its symbol dies** (#247, decided 2 Dec 2026,
built 3 Dec 2026). As first built in phase 5 an index was handed out once and
never freed, and a bindings vector never shrank. The review after phase 5 (#211)
measured what that costs: 300,000 gensyms each bound once by `progv` leave a
world 4 MB larger for good, every collection copies the empty cells, and a
thread that later binds a late symbol allocates a vector of 300,000 cells
inside one instruction. A world is kept for months, so this would be met.
SBCL has the same shape and ends in "thread local storage exhausted".

The collector closes them up. While it scans, each live symbol that has
an index notes where it is, under its index. Afterwards the live indices,
in their order, are renumbered 0, 1, 2, ... with no holes: each holder's
`CELL` is rewritten, the counter becomes how many there are, and in every
process's bindings vector (`binding::close_up_cells`) each live cell moves
down to its new index in one upward pass and every other cell is emptied.
A vector longer than the next power of two above the counter is cut back
to it when the heap has room for the shorter copy. This is safe because
nothing keeps an index but its symbol: a binding record names the symbol
and finds the index through it when it unbinds, and a symbol bound
anywhere is alive. Nothing new is saved, so the image format does not
change, and `collect_for_image` collects a second time when the first cut
a vector, so the saved world does not carry the long one as garbage.
`a_dead_symbols_cell_index_is_freed` binds 100,000 gensyms by `progv`,
twice, and the saved world stays within 16 KB of its size before.

We first built a free list instead: dead indices were handed out again,
lowest first, and live ones stayed where they were. The test above then
found the world 260 KB larger after the first churn. Between two
collections nothing is free, so the counter had climbed past thirty
thousand when a system special was first bound, and that special's index
held the vector at 32,768 cells for good. Closing up makes a vector's
length depend only on how many live symbols hold an index, and it replaced
the free list, which made the code shorter.

**What an image says about indices is checked** (#244, built with #247). A
loaded counter must fit the heap, every symbol's `CELL` must be `nil` or a
fixnum below the counter, and no two symbols may hold the same index
(`Heap::verify`, `Inconsistency::BadCellIndex`). A counter of 2^62 used to
reach the first binding, whose size computation overflowed; growing a
vector now asks whether the heap has room, and a binding that cannot get it
is `HeapExhausted` before any record is pushed (`binding::make_room`), so a
full heap never leaves a record without its cell. And a binding record's
datum must be a symbol (#245): `Vm::start` undoes every binding left on
the stack, undoing one reads its symbol's `CELL`, and a record naming the
fixnum 5 panicked at the first form.

We considered two others. Documenting the bound costs nothing and leaves
the leak. Giving no index to an uninterned symbol, and binding those through
a short list in the process, removes the one way to make indices without
bound in a few dozen lines and without touching the collector; it was the
review's recommendation. We chose the complete answer: it also covers a
symbol that was interned and then uninterned, and it leaves one way to bind
a variable and not two.

What it costs is care in the part of the machine that is hardest to get
right, and one new thing to watch. Which index a newly bound symbol gets now
depends on which were free, and so on when a collection last ran. Nothing
the warm rebuild runs may make that differ between two rebuilds, or C2 and
C3 would differ in a symbol's `CELL`: the rebuild binds only interned
symbols, whose indices are never freed, and the fixpoint tests are what
would say if that stopped being true.

Until #175 the value lived in the symbol and the old one in the record,
Genera's scheme on hardware that had none of Genera's help, and a switch
**swapped** every binding of the leaving process out and of the arriving
one in, walking both stacks in one step. Measured on #175, 25 M steps of
arithmetic at the bottom of N nested bindings of one variable:

| Depth | Alone | With one other thread | After #175, with one |
| --- | --- | --- | --- |
| 0 | 2.27 s | 2.37 s | |
| 1,000 | 2.14 s | 3.08 s | |
| 10,000 | 2.02 s | 9.87 s | 2.61 s (2.56 s alone) |

At depth 100,000 a switch took several milliseconds, inside one step. The
last column is a different machine's run of the same test, two million
steps of arithmetic below 10,000 bindings, beside a thread that yields in a
loop; the cost the thread adds is gone.

Rejected: walking only the binding records at a switch (a small change, but
a switch still grows with the bindings open, so rule 9's fault is smaller,
not gone); *deep binding*, a search of the stack of bindings at every
reference (a switch is free, a reference is not).

## Scheduling

In the machine, round robin, deterministic. A process runs until:

1. its slice ends: the step budget is the preemption, as Erlang counts
   reductions (`one_slice` calls `Vm::preempt`);
2. it calls `%process-yield`;
3. it blocks on a host request, and is then **parked**: the next process
   runs, and the host answers the parked request between slices
   (`process::waiting_request`, `vm::drive`);
4. it waits for another process, and parks (below);
5. it ends.

All of it happens inside the machine's step (`Vm::step` around
`step_here`), so `Status` and the hosts are unchanged. Only the **main
process** halts the machine. Each host call (a REPL line, `eval_source`, a
build) runs in it: `Vm::start` and the host entry points switch to it first
(`process::focus_main`). Other processes run interleaved with it whenever
the host runs the machine. The terminal REPL gives them no time while it
waits for a line, because it reads standard input itself.

Rejected: a scheduler process in Lisp, which puts a trip through Lisp into
every switch for a policy nobody needs yet. Priorities are not built.

## Waiting

**A process that waits for another parks in the scheduler** (#147, decided
28 Nov 2026). Waiting for a mutex, a wait queue, a thread to end, a channel
or the console is one function, `%wait-until test :on object :timeout
seconds`, and three steps:

1. **Say what it waits for**, `%process-wait object`: the process's `WAIT`
   slot. Any wake-up it had is spent.
2. **Test** whether it has happened, and stop waiting if so.
3. **Park**, `%process-park`: the `PARKED` slot is set, and from the next
   step the scheduler passes the process over. Whoever makes what it waits
   for happen calls `%process-wake object`, which gives every process
   waiting for that object a wake-up (`WAKE`); it runs again, and goes back
   to step 2.

Waiting begins *before* the test, so a change that falls between a test and
the park is not lost: its wake-up is kept, and makes the park return at
once. This is the *permit* of Java's `LockSupport.park`, and the reason the
scheme needs no lock around the test. A wake reaches *every* waiter on the
object (a broadcast), and each tests again: waking only one is cheaper, but
a woken waiter ended before it could act would take the wake-up with it.

What wakes what: `release-mutex` wakes the mutex; `condition-notify` wakes
the waiter's token; a channel's partner wakes the waiter or the select's
selection; the machine wakes the process object when a process ends, which
is what `join-thread` waits for; letting go of the console, and the main
process beginning to wait, wake `%console-owner`.

**A deadlock is found for nothing.** When the running process parks and no
other can run, and nobody waits on the host, every process is waiting for
another and none will ever be woken. The machine gives the main process the
wake-up `:deadlock`, and its wait signals `thread-deadlock` (SBCL's name for
the condition it signals for a cycle of mutexes). A deadlock among
background threads while the main process waits on the host — for the next
event, say — is not found: an event may yet wake one of them.

**A world with nothing to do is idle.** A parked process is not runnable,
so `vm::can_run` is false when every process is parked or waiting on the
host, and the page stops running slices (`docs/display.md`, decision 2).

Measured on #147, twenty runs of `(dotimes (i 20000) nil)`:

| | Polling | Parked |
| --- | --- | --- |
| no other thread | 0.47 s | 0.39 s |
| 100 threads blocked in `receive` | 4.99 s | |
| 100 threads blocked on a mutex | 15.8 s, and out of budget | 0.42 s |

(The parked figures include starting the world, about 0.3 s.) Rejected:
polling, which charged every waiting thread's turn to whatever form was
running, so a form that fitted its budget alone failed because others
waited; and the browser's world never idled with a thread in it.

## Time

**The machine has no clock, and never will** (#147). Carsten asked why; the
reasons:

1. **Rule 2.** The core builds for `wasm32-unknown-unknown`, which has no
   clock to read.
2. **Determinism.** The same image run for the same steps gives the same
   result. The fixpoint, every step count and slicing that cannot be seen
   rest on it.
3. **Images.** A world saved mid-computation and loaded next week must not
   hold a stale time.

So time reaches Lisp as an answer from the host, like a file's text:

- `%current-time` is a host request answered with the milliseconds since
  1970 (`Host::now`; a host with no clock, such as the tests', says 0).
- `%process-park` with a deadline in those milliseconds asks the host to
  wake it then, a `%TIMER` request, instead of parking for a wake-up alone.
  A host answers a timer only once its time has come (`host::next_due`);
  when nothing else can run, it waits for the first (`host::serve_timer`,
  `Host::sleep_until`), and a host with no clock lets it go at once. A
  wake-up that comes first gives the timer up (`host::withdraw`), and the
  process tests again.
- The page answers from `Date.now()`; when its world is idle with a sleeper
  in it, it sets a timeout for the time `Quokka::next_timer` names.

On these: `sleep`, and a real `:timeout` on `join-thread`, `grab-mutex` and
`condition-wait`, which answer as SBCL's do when it passes. `(sleep 0.5)`
in a world with nothing else to do leaves it idle for half a second.

## Ending a process

`%process-terminate` only **asks**: it sets the target's `TERMINATE` slot
and withdraws its host request. The machine acts at the target's next step
at which ending is safe (`Vm::deliver_termination`). It then sets the unwind
register to a symbol no record matches, `%TERMINATE-PROCESS`, and the
ordinary unwinder passes every record, running each `unwind-protect` cleanup
in the process's own context and undoing each binding. At the bottom of the
stack the process ends as terminated. Unwinding is a mode of the machine
rather than a call, so this works at any instruction boundary. The main
process cannot be ended.

A step is **not safe**, and the end waits, in two cases:
1. The innermost record is a `PAUSED` one: a cleanup that an unwind is
   running has not finished.
2. The library's special `%interrupts-deferred` is true. The library sets
   it around taking and letting go of a lock and around a channel's
   bookkeeping (`%without-interrupts`), and clears it again while a thread
   waits (`%with-interrupts` in `%wait-until`), so a waiting thread can
   always be ended.

These are SBCL's `without-interrupts` and `with-interrupts`. The first
version ended a process at once. The second review of the channels found
the consequence: a thread ended while letting go of a mutex skipped the rest
of the cleanup, and the mutex stayed held by a thread that no longer
existed. `ending_a_thread_waits_until_it_is_safe` sweeps eighty moments;
with the old `with-mutex`, 29 of them left the mutex held. Image format 11
(the slot).

**Winding down.** A form that runs out of its step budget, and one the
browser's Stop gives up, is ended the same way (#173): the main process is
told to end, and gets `WIND_DOWN`, a million steps, to run its cleanups
before its stack is dropped (`vm::wind_down` for the budget,
`vm::begin_winding_down` and the host's own loop for Stop).

Three rules for it were decided on 2 Dec 2026 (#249), after the review of
phase 5 (#211) read what the first version did, and built on 3 Dec 2026.
The heap keeps a flag, `main_only`, set by `vm::begin_winding_down` and
cleared by `vm::end_winding_down`. It is not saved in an image, since a
world is saved only when idle, and Lisp never sees it. While it is set,
`process::next_runnable`, `can_run` and the lists of waiting requests leave
out every process but the main one:

- **Stop only asks.** `vm::begin_winding_down` sets the request to end and
  returns, and the page's ordinary loop of slices does the winding down
  (`Quokka::wind_down` in the browser host). The first
  version ran up to fifty slices inside the one call from the page's Stop
  handler, which froze the page and broke rule 4.
- **Only the main process runs while winding down.** The first version went
  on with the round robin, so with N busy threads the cleanups got one part
  in N+1 of their allowance.
- **Only the main process's requests are answered then.** The first version
  answered every waiting request, so a background thread's console read
  could take a line typed for the next prompt.

The budget is counted in the steps the main process runs, not the slices
it is offered. The page gives a process being stopped no event, and a wait
for one ends the winding down, since an event is the person's and is for
what runs after the Stop. `a_stopped_form_winds_down_alone` stops a form
whose cleanup takes 400,000 steps beside five threads that never end; run
round robin it got a sixth of the million steps and was dropped half done.

Each makes winding down do one thing, let the abandoned form clean up. What
it costs: a cleanup that waits for another thread, a `join-thread` inside an
`unwind-protect`, cannot finish, because that thread does not run; it uses
up its allowance and is dropped, as a cleanup that loops is.

## A step allowance

A process other than the main one may be given a **step allowance**
(#223, 3 Dec 2026): a number of its own steps after which the machine ends
it. The allowance lives in the process's `ALLOWANCE` slot, which holds nil
(no allowance), a fixnum (the steps left), or t (spent). At each step the
running process takes, `Vm::count_allowance` lowers the count, and the step
that spends the last of it sets the slot to t and calls
`process::tell_to_end`. From there the end is the one described above: at
the process's next safe step it unwinds to its base, running its cleanups.

Lisp sees two primitives. `%process-allow-steps` gives a process an
allowance and answers t, or nil for the main process and for one that has
ended. `%process-allowance-spent-p` says whether a process ran out. No
primitive answers how many steps are left, for the same reason rule 4 hides
the slice budget: a program that could read the count could behave
differently as it falls. A process made by one with an allowance gets one of
its own, as large as what its maker has left, so a thread started by a
limited form cannot keep that form waiting for ever.

Only the process's own steps count. Steps of other processes, steps while
it is parked, and how the host slices the run make no difference, so a
process is given up at the same point on every machine and in every run.
`a_step_allowance_ends_a_thread` checks this: a thread that shares the
machine with a busy one counts exactly as far as one alone.

We considered two other ways to bound a replayed form. A time limit from the
host's clock was simpler, but whether a form is given up would then depend
on how fast the machine is, and a world might open on a laptop and not on a
phone. Leaving Stop as the only answer cost nothing to build, but needed a
person at the keyboard. The allowance costs a process slot (image format
13) and one slot read per step for a process that has none.

Replay is the one user so far: each listener form replayed runs in a thread
with `%replay-step-allowance` steps, a hundred million (`listener.lisp`).
**A thread gives itself its allowance**, as its first act. Given by its
maker after `make-thread`, it raced the scheduler: a slice that ended
between the two calls let the thread run up to a slice uncounted, so the
point a form was given up at depended on the host's slice size (found on
3 Dec 2026, when `a_step_allowance_ends_a_thread` saw a lone thread count
7,386 and one beside a busy thread 7,101).

## The compiler's state

#111 decided that the compiler's globals (`%code`, `%constants`, ...) become
special variables bound in `compile-form`. That needs special variables in
tier 0, which means the Rust interpreter learning dynamic binding. Instead,
**every thread binds them at its base**, in `%thread-run` (`threads.lisp`),
with a `let` and a local `special` declaration: the compiler's `setq` then
writes the thread's own binding, in its own value cell, apart from every other
process's. This is bordeaux-threads' `*default-special-bindings*`. The
compiler and the interpreter are unchanged, and so is the fixpoint.
`threads_share_a_world` compiles in three threads at once; without the
bindings, the three corrupt each other.

## Shared memory

One heap, shared, as principle 1 decides. A primitive is one step and no
switch falls inside a step, so `%compare-and-swap-svref` is atomic, and the
mutexes are built on it. Races between processes on shared Lisp data are the
program's to prevent, as in SBCL. The system's own shared tables (the
definitions, the dispatch caches, the compiler's four persistent tables) are
not locked; two processes defining things at the same moment could race.

## The Lisp interface

`lisp/library/threads.lisp`, package **`QUOKKA-THREAD`**, SBCL's `sb-thread`
names, so that code written for SBCL, or bordeaux-threads' SBCL backend,
reads the same:

- `make-thread function &key name arguments`, `join-thread thread &key
  default timeout` (with a default, a second value `:abort` or `:timeout`
  says why there were no values), `thread-yield`, `current-thread`, `main-thread`,
  `list-all-threads`, `thread-name`, `thread-alive-p`, `terminate-thread`;
- `thread-error`, `join-thread-error` with `join-thread-problem`
  (`:abort`, `:timeout` or `:self-join`, and SBCL's report for each),
  `thread-deadlock`;
- `sleep`, CL's, in `COMMON-LISP`;
- `make-mutex`, `mutex-owner`, `grab-mutex`, `release-mutex`, `with-mutex`;
- `make-waitqueue`, `condition-wait`, `condition-notify`,
  `condition-broadcast`.

A thread that waits parks (above). A thread's base binds the compiler's
state, and offers an `abort` restart, *Terminate this
thread*. An error nobody handles ends the thread, with a line on
`*error-output*`, which a host keeps apart from what programs print (#110). With the debugger on (#131) it opens in that thread, and the
banner names it.

## The console

The console has one reader at a time, and it is the main process's.
A background thread that reads the console waits, in `%await-console`,
until two things hold:

1. The main process is itself waiting on other threads: it is in
   `join-thread`, `grab-mutex` or `condition-wait`, which set
   `%main-waiting` through `%wait-until`.
2. No other background thread holds the console.

It then takes the console with the atomic compare-and-swap, for a line.
A debugger in a background thread takes it for its whole session, so its
banner appears only when the person can answer it. Each thread reads into
a buffer of its own, its binding of `%console-input`, so two threads' lines
never mix. SBCL also makes a background thread wait for the terminal.

**A thread says that it is waiting** (#265, decided 2 Dec 2026, built
3 Dec 2026 in `%say-waiting-for-console`). The banner waits for the console, and the review after phase 5 (#211)
found what that hides: with the debugger on, a thread that signals an error
says nothing at all until the main process joins it, and a thread nobody
joins fails without a word. So before a debugger in a background thread
parks in `%await-console` it writes one line to `*error-output*`, such as
`; thread "bad" is waiting for the console: boom`, unless it can take the
console at once. We considered leaving it,
since `list-all-threads` shows the thread; but a person has to think to
look. The line a thread writes when it ends with the debugger off is built
whole and written in one call, because written in pieces it could be cut in
two by what another process printed.

The review of #34 found what happened without this. A background
`read-line` took the next line typed for the REPL. A debugger in a thread
read lines meant for the main process. Two threads reading at once lost
characters from each other's lines.

## What the review found

The review of #34 reproduced three faults, each fixed with a test:

1. **A saved register set the machine could not resume.** A hand-made image
   whose background process had a function that is not compiled code, or a
   request that is not a request, was accepted, and panicked the machine
   when the process ran. `Heap::verify` now checks every set that will be
   resumed as it stands (`a_process_that_cannot_be_resumed_is_refused`).
   At first that meant every saved set and not the live one, since a host
   that starts a computation replaces the main process's function and
   request. The review after phase 5 (#246) found a host that does not:
   `vm::one_slice` carries on whatever the live registers hold, and a
   request register holding a fixnum loaded and panicked. Every set with a
   stack is now held to a compiled function, and every request to a record
   whose state is a symbol and, while it waits, whose kind is a symbol with
   the argument `host::decode` reads for it
   (`a_main_process_that_cannot_be_resumed_is_refused`). `find_fetch`
   fetches nothing from a function register that is not a function, so the
   machine faults there instead of panicking.
2. **The console**, above (`a_thread_waits_for_the_console`).
3. **A waiter terminated inside `condition-wait`** left its token in the
   queue, and the next notification woke the dead token. `condition-wait`
   then took its token out as it unwound, with `remove` and without the
   mutex, which the review after phase 5 found was a race of its own
   (#252): a slice ending inside the `remove` wrote a stale queue back,
   and notifications were lost. Now a leaving waiter never edits the
   queue. One compare-and-swap on its token decides between a notifier
   (nil to t) and the waiter leaving untold (nil to `:gone`); a notifier
   passes over a gone token without spending the notification, a waiter
   whose token is t answers t even if its timeout came first, and the
   next waiter to arrive, holding the mutex, drops the gone tokens
   (`a_condition_notification_is_never_lost`, on a host whose clock moves).

It also found some minor faults, fixed:

- `with-mutex` took the mutex before entering its `unwind-protect`.
- A background thread reading lines renewed the main form's step budget.
- This file said `progv` where the code binds with a `let`.

## Channels (layer 1 of the plan for item 5)

`lisp/library/channels.lisp`, in `QUOKKA-THREAD`: Go's model with Lisp
names, built on the threads above.

- `make-channel &key capacity`: 0, the default, is a meeting place; with a
  capacity it is a buffer.
- `send` waits while the channel is full, and on an unbuffered channel until
  a receiver has taken the value.
- `receive` returns the value and t, or nil and nil once the channel is
  closed and empty.
- `try-send` and `try-receive` never wait.
- `close-channel`; sending on a closed channel is a `closed-channel-error`.
- `select` takes the first clause that can go, *in the order written*.
  Go chooses at random; Quokka keeps its programs deterministic.
- `spawn-task function &rest arguments` returns a channel that receives the
  function's value and is then closed: a future. An error in the task is
  carried to `receive` and signalled there, as Clojure's futures do, and so
  is a task ended without a value (a `thread-error`). `function` may be a
  name, which layer 2 will require, since a closure cannot cross into
  another heap.

**The algorithm is Go's runtime's** (`runtime/chan.go`):
- Every operation is one critical section, under one lock for all channels.
  A `select` therefore takes the lock once for all its channels and cannot
  deadlock with another.
- An operation completes at once, through a waiting partner or the buffer,
  or else queues a *waiter* on the channel and waits.
- Only a partner completes a waiter, under the lock, so a waiting thread
  reads one flag that goes from nil to t once.
- A select's waiters share a *selection*: the first partner to complete
  one completes the select, and the others are passed over.
- An operation and its cleanup are one region in which the thread cannot
  be ended. Only its waiting can be interrupted, and the cleanup then
  cancels the waiter whole.
- Arguments are checked before the lock is taken, so a handler for the
  error can use a channel.
- Closing a closed channel is an error, as in Go.

**What the review found.** The first version matched partners less
directly, and the review reproduced six faults, each now a test
(`channels_review_findings`):
1. A sender waiting when the channel was closed could both deliver its value
   and be told it failed.
2. A select that sends and a select that receives deadlocked.
3. `try-send` could wait, after a receiver was terminated.
4. A terminated sender left its value in the channel.
5. A task ended without a value left its receiver waiting for ever.
6. A select clause whose body returned `:none` was taken for no clause.

The plan, decided on #34 for item 5 (27 Nov 2026):
- one OS thread per world for good;
- a pool of worker worlds, one per core, sharing nothing, with copying
  channels and code fetched from the main world on demand;
- the same names on both layers.

Layer 2 is not built; #132 holds its design.

## Left for later

- A `Fault` that ends a background thread is kept as the process's result,
  but nothing is written on the console, since the thread's own Lisp never
  runs again. `join-thread` reports it.

- **`interrupt-thread`, and Ctrl-C into the debugger.** Both need to call a
  function inside a process at an arbitrary instruction boundary, and to
  return from it leaving the process's operand stack exactly as it was. The
  plan is an *interrupt frame*: a frame whose return restores the saved
  `Values` register and pushes nothing, marked in its header. It is not
  built.
- **Layer 2**, the worker pool (#132). One OS thread per world is decided
  (#34 item 5).
- **Locking the system's shared tables.**
