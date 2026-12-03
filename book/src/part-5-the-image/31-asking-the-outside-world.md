# Asking the outside world

> *Where this fits.* Chapter 30 made the whole system a file that can be saved
> and resumed. Everything in it so far happens *inside* the heap: no Lisp
> program has been able to read a file, ask the time or draw on a screen. This
> chapter gives Lisp its first way to ask the outside world for something, and
> it makes that asking **asynchronous** from the very first request, before
> anything could be built on a shape that would have to be torn out later. By
> the end you will be able to save a world while it is still waiting for a
> file, and finish the computation in a different process.

## The question that started it

This chapter began with a question asked late at night, about the window
system that is still four phases away. Many Lisp programs running side by
side, windows to redraw, an editor updating as you type, files read and
written: *aren't we building an operating system?*

Yes. Genera, the operating system of the Symbolics Lisp machines, was one.
Smalltalk-80 was one. Oberon, one of Quokka's three ancestors, was one. And
the design already said so: Quokka will have *processes*, lightweight threads
that the VM switches between. That is phase 3, and none of it was built here.

What *was* worth doing straight away was checking which decisions in the
current code would be expensive to undo once phase 3 arrived. Issue #34 lists
four. The most urgent was **the host interface**.

The **host** is whatever is running Quokka: the native terminal program on
your computer, or the browser tab. The VM itself is not allowed to touch files,
clocks or screens (rule 2); everything it needs from the outside world, it has
to get from the host. The *host interface* is how it asks.

## What reading the code turned up

The host interface was a Rust trait, roughly:

```rust
pub trait Host {
    fn write_stdout(&mut self, s: &str);
    fn read_source(&mut self, name: &str) -> Result<String, HostError>;
}
```

`read_source` takes a name and returns the file's text, there and then. That
is a **synchronous** call: the caller waits until the answer comes back.

It turned out that *nothing in Lisp could call it.* No primitive used the
host at all. The only callers were the terminal program and the browser
console writing their own banners. The trait had the wrong shape, but no Lisp
program was waiting on it yet.

And a file in the repository had seen this coming. `slice.rs`, written in
phase 0, said:

> There will be a third case, `Blocked`, when the browser needs to load a
> source file asynchronously … It is deliberately not here yet — … the shape
> of the request should be decided when there is a real caller for it rather
> than guessed now.

So the job was not "make a trait asynchronous". It was to give Lisp its first
way to reach the outside world and make it asynchronous from the start, with a
real caller so that the design was made for a real use rather than guessed at.
The design already named the first caller: *"Before Quokka has file hosts,
Lisp source files are loaded through a single host primitive."*

## Why a synchronous call cannot work in a browser

A browser tab runs your page on one thread. That thread is driven by an
**event loop**: the browser keeps a queue of things to do, such as a key being
pressed, a timer firing or some data arriving, and takes them off one at a
time, running a little JavaScript for each. While one piece of JavaScript is
running, nothing else happens. The page does not repaint. Clicks do not
register. That is what a "frozen tab" is.

Reading from the browser's storage or the network takes time, so the browser
never makes JavaScript wait for it. You ask, you get back a **Promise**, an
object that stands for "the answer, when it arrives", and your code finishes.
Later, once the answer is there, the browser puts a new item on the event
loop's queue, and a callback you supplied runs with it.

A `read_source` that returns the text immediately cannot be written on top of
that. The only way to get the answer would be to sit in a loop until it
arrives, and while you sit there, the event loop stops, and the answer, which
is delivered *by* the event loop, never arrives. Rule 4 exists for exactly
this reason: the VM runs in slices and hands control back so that the browser
keeps turning.

## Three ways to be asynchronous

| | how | why not |
| --- | --- | --- |
| **Rust `async`** | the host interface returns a `Future`, and the VM `await`s it | a `Future` is state on the Rust side: rustc compiles the waiting into a hidden state machine. No image could save it, and it needs an *executor* to drive it, which the core crate cannot depend on (rule 2). Rule 4 says execution state lives in the heap. |
| **Callbacks** | the VM hands the host a Rust closure to call with the answer | a closure cannot be saved in an image either, and when the host calls it, it calls *into* the VM from outside any slice |
| **Requests in the heap** | the program leaves a request in the heap and the machine stops; the host reads it, does the work however suits it, writes the answer back into the heap and runs the next slice | — |

The third won. Notice that the reason the first two lost is the same reason in
both cases, and it is the reason chapter 30 worked at all: anything that is
not in the heap is lost when you save the world. A request that is heap data
survives being written to a file. A future or a closure does not.

## A system call, in miniature

If you have used an operating system, you have seen this shape already, from
the other side.

When a program on Linux wants to read a file, it does not read the disk. It
makes a **system call**: it puts the request in a known place and hands
control to the kernel, the part of the operating system that is allowed to
touch hardware. If the data is not ready, the kernel puts the program to
sleep, runs something else, and wakes the program up when the answer arrives.
To the program it looks as though `read` simply took a while and returned.

Quokka's version has the same three parts. The running computation is the
program. The host is the kernel. And the request sits in the heap, in a
register:

```text
   Lisp program                     VM                          host
   ────────────                     ──                          ────
   (%read-source "a.lisp")  ──▶  intercepts it,
                                 builds a request record,
                                 puts it in Register::Request,
                                 slice ends: Blocked     ──▶  pending(heap)
                                                              → ReadSource("a.lisp")
                                                              …reads the file,
                                                              now or later…
                                                         ◀──  complete(heap, Ok(text))
                                 next slice: picks up
   gets the text back     ◀──    the reply, pushes it,
   as if it had returned         carries on
```

There is a name for this arrangement in systems programming: a
**completion queue**. Linux's io_uring has a submission ring, where programs
put requests, and a completion ring, where the kernel puts answers. Windows
has *I/O completion ports*. In design-pattern books it is called the
**proactor** pattern. Quokka's version held one request at a time when it was
built, because until phase 3 there was only one computation to make
requests. Now each process holds its own (chapter 90), and a host can list
every request that is waiting and answer them in any order (chapter 94),
which is closer still to a completion queue. The shape is the same.

## How it is built

The code in this section is as it was first written, for the one request
there was. On 4 Dec 2026 the same places handle ten kinds of request, from console
output to the journals of chapter 117: nine primitives leave a request, and
`%process-park` with a deadline leaves a tenth kind, a timer. Each place has
grown to match. The machine's check in `vm.rs` is a chain over the nine
primitives, `Request` has ten variants, the native host's `serve` answers a
timer only once its time has come, and with the library loaded a failure is
signalled through the library's conditions. The shape of each is the one
shown here.

The primitive is `%read-source`, with a `%` because it is not Common Lisp
(chapter 22). It is the first primitive that **does not return**. When the VM
meets it, the machine does the work itself rather than calling the primitive
table, exactly as it already did for `error`, `funcall` and `values`:

```rust
if index == primitives::index(primitives::Prim::ReadSource) {
    // ... check there is one argument and it is a string ...
    let request = crate::host::make_request(self.mc, "%READ-SOURCE", name, tail);
    self.mc.set_register(Register::Request, request);
    return Some(Transition::Block);
}
```

`Transition::Block` is new. It ends the slice with `Status::Blocked`, the case
`slice.rs` promised in phase 0.

The request record is an ordinary five-slot vector:

| slot | what |
| --- | --- |
| `KIND` | which primitive asked, as a symbol: `%READ-SOURCE` |
| `ARGUMENT` | the file's name |
| `TAIL` | whether the call was the last thing its function did |
| `STATE` | `%WAITING`, `%REPLIED` or `%FAILED` |
| `REPLY` | the answer, or the condition to signal |

The `TAIL` slot is there because of chapter 28's tail calls. If
`(%read-source …)` is the last thing a function does, its answer has to be
*returned from that function* rather than left on the stack for the next
instruction. By the time the answer arrives, the machine has forgotten which
kind of call it was, so the record remembers.

The host's side was two functions. `pending` reads the request out of the
heap as a Rust value, which in this step had one kind:

<!-- historical -->
```rust
pub enum Request {
    ReadSource(String),
}
```

and `complete` writes the answer back. A host that can answer straight away,
meaning the native terminal or the tests, used a third function that did
both. This is the code of that step; today's `Request` in
`crates/quokka-vm/src/host.rs` has a kind for every request that came after
(the console, the display, events, the clock, timers and journals), and
today's `serve` follows below:

<!-- historical -->
```rust
pub fn serve(heap: &mut Heap, host: &mut dyn Host) -> bool {
    let Some(request) = pending(heap) else {
        return false;
    };
    let reply = match request {
        Request::ReadSource(name) => host.read_source(&name),
    };
    complete(heap, reply)
}
```

That is the whole cost of "asynchronous" for a native host: one call between
slices. The protocol allows the answer to come later. This host just happens
to have it already. The old `Host` trait survives, demoted to what it really
was: a way for a host that can answer at once to answer.

It is still one call between slices, but since processes (chapter 90) there
can be several requests waiting at once, one for each process that asked,
and a timer must not be answered before its time. So `serve` now asks
`next_due` for the first request that can be answered at the host's present
time, and `serve_request` answers that one by its kind:

```rust
pub fn serve(heap: &mut Heap, host: &mut dyn Host) -> bool {
    let now = host.now();
    let Some((at, request)) = next_due(heap, now) else {
        return false;
    };
    serve_request(heap, host, at, request)
}
```

On the next slice the machine sees the register is not empty and picks up the
answer:

```rust
fn resume_request(&mut self, record: Value<'h>) -> Transition {
    use crate::host::request;
    let state = self.mc.slot(record, request::STATE);
    if self.mc.symbol_is(state, request::WAITING) {
        return Transition::Block;
    }
    let reply = self.mc.slot(record, request::REPLY);
    let tail = self.mc.slot(record, request::TAIL) != Value::NIL;
    self.mc.set_register(Register::Request, Value::NIL);
    if self.mc.symbol_is(state, request::FAILED) {
        ...
        return self.start_unwind(reply, Value::NIL);
    }
    if tail {
        self.mc.set_register(Register::Values, Value::UNBOUND);
        self.do_return(reply)
    } else {
        self.push_fresh(reply);
        Transition::Continue
    }
}
```

A failure becomes a **condition** (chapter 20) of type `file-error`, which is
Common Lisp's own type for it, signalled through the same unwinding `error`
uses. The cut part hands it to the library's handler first, when the library
is loaded, so that it is signalled in Lisp as every error is (chapter 81). A `handler-case` written for SBCL will catch it here too.

## What it buys

The VM never waits inside a step. The native host answers before the next
slice; the browser host answers between slices when it can, and leaves a
request waiting, the next event, say, until it can (the status at the end
of this chapter says how that turned out). It is the same protocol in both
cases.

Determinism survives. The computation is frozen until the answer arrives, so
it cannot tell whether it waited a microsecond or a minute. Rule 4 says
slicing must be invisible to the program, and this keeps it invisible across
I/O too.

A pending request can be saved in an image, and this test is the point of the
whole design:

```rust
start(&mut heap, r#"(cons (%read-source "hello.lisp") 7)"#);
assert!(matches!(slice(&mut heap), (Status::Blocked { .. }, None)));

let bytes = crate::image::save(&mut heap);
drop(heap);
let mut reloaded = crate::image::load(&bytes, 1 << 22).expect("loads");

assert_eq!(
    pending(&mut reloaded),
    Some(Request::ReadSource("hello.lisp".to_string())),
    "still waiting, in a process that never made the request"
);
```

The program asked for a file. The world was saved while it waited, and the
process that saved it exited. A new process loaded the image, found the
request still sitting in the register, answered it, and the computation
finished with `("hi" . 7)`. With a Rust future or a callback this test could
not even be written, because the thing that was waiting would have been in
the process that exited.

And it generalises. When this chapter was written we predicted that in phase
3 *blocked* would become *parked*: instead of ending the slice, the scheduler
would move on to another process and come back once the answer was in; each
process would hold its own request, and the `Request` register would become
the running process's one, kept close to hand; and the protocol would not
change.

The prediction held, with one change of detail. Since processes arrived
(#34, chapter 90), each process object has a slot for the request it waits
on, and the `Request` register is the running process's, cached while it
runs. A process that asks the host for something is parked, and the
scheduler passes to the next process that can run. The slice still ends
there, though, even when another process could run: the host answers only
between slices, and carrying on made the process that asked wait out the
rest of a slice it did not need (#174). The protocol did not change.
`pending` and `complete` work as this chapter built them, and phase 4 added
two functions beside them, `waiting` and `answer`, for a host that leaves
one request waiting while it answers others (chapter 94).

## The decision: the interpreter has no I/O

`%read-source` works only in compiled code. Called from the interpreter, it is
refused:

```
; bad %READ-SOURCE: asks the host for something, which only compiled code
  can do: the interpreter is the bootstrap evaluator and has no I/O
```

The interpreter exists to build an image. It reads its own sources from
`include_str!`, builds the image, and is never run again (chapter 24, #25).
Giving it I/O would have meant writing the whole blocking mechanism twice, for
an evaluator that nothing will run once #33 lands. It also makes #29's idea
stronger: a browser build without the interpreter loses nothing it could have
done with the outside world.

The refusal is loud on purpose. Chapter 29 found an interpreter that would
have quietly returned the wrong value when handed compiled code, and drew the
lesson: a rule enforced on one side only is enforced only where somebody
happened to test it.

The cost was real, and it was temporary. Until #33 compiled the prelude, the
only places `%read-source` could run were the compiling REPL and the tests.
Chapter 32 did that, and since then every world is compiled and can ask the
host for anything.

## Found on the way

A primitive reached by `multiple-value-call` skipped the machine. The
instruction behind `multiple-value-call` called the primitive table directly,
while every other way of calling a function went through the machine's own
check for the primitives it must handle itself. So
`(multiple-value-call #'funcall …)` was already wrong, and `%read-source`
would have fallen through the same gap. It now goes the same way as every
other call, and a test sends `%read-source` down all three side roads,
`funcall`, `apply` and `multiple-value-call`.

Compiled code could not catch a primitive's error. The interpreter turns an
error inside a primitive, such as `(car 5)`, into a condition that a
`handler-case` can catch; the VM simply stopped. It was fixed straight
afterwards, as #36, and turned out to be four faults rather than one, which
chapter 28 has. Since then a compiled `handler-case` catches a `file-error`
from a missing file, which is the two changes meeting.

The image format lasted two days. Adding a register added a word to the image
header, so `FORMAT_VERSION` went from 1 to 2, and chapter 30 had fixed that
format two days earlier. That is an honest measure of how stable a format is
before anything depends on it, and it is why #34 says the format is stable
for phase 1 rather than forever. The new word went at the *end* of the header,
so every earlier word kept its position and the byte offsets in chapter 30's
tests stayed true.

## Trying it

```bash
cargo run -p quokka -- bootstrap --compile
```

```
boot> (%read-source "hello.lisp")
"(+ 1 2)
"
boot> (cons (%read-source "hello.lisp") 7)
("(+ 1 2)
" . 7)
boot> (%read-source "nope.lisp")
; FILE-ERROR: not found: nope.lisp
```

## Status

Built: the protocol, the first request, the synchronous driver, and an image
that can be saved while a request is waiting.

Built since, in phase 2: output, `load` and the browser's half. Chapters 39
and 40 tell the first two, and chapter 94 the browser host as phase 4 left
it; this section tells what we expected of each when this chapter was
written, and how that came out.

Output was not built then. `write_stdout` was the host writing to its own
screen. Output in Common Lisp means *streams* and the special variable
`*standard-output*`, and special variables were #34's third question. And
`load`, which reads a file and evaluates each form in it, was to be ordinary
Lisp written on top of `%read-source` once there was a `read-from-string` to
write it with. Both came out as expected. Special variables are chapter 35;
`*standard-output*` is a console stream whose every write is a
`%write-console` request, built on this same protocol (chapter 39); and
`load` is ordinary Lisp over `%read-source`, written once there was a Lisp
reader to write it with (chapter 40).

The browser's half was not built either. The browser console interpreted,
and compiled code could not call the interpreted prelude until #33, so there
was not yet any compiled computation running in a tab that could block. We
expected the browser host to be a small JavaScript loop: run a slice; if it
ended `Blocked`, call `pending`, start the Promise, and when it resolved call
`complete` and run the next slice.

The loop of slices came as predicted, though written in Rust, and the
Promise did not. Since #84 the page fetches a world built natively, carries
no interpreter, and runs the world in slices. The loop is `Quokka::run` in
`crates/quokka-wasm/src/lib.rs`, and the page calls it from a timer: it
answers the requests it can, runs a slice, and returns, so that the browser
paints between calls. It answers from what the page already holds, so no
request waits on a Promise. A console write goes to the output the page
collects, an event comes from a queue the page fills, the journals are
handed over before the world starts, and `%read-source` is always answered
with a `file-error`, not found. A request it cannot answer yet, the next
event or a timer not yet due, it leaves waiting, and when nothing can run
until one is answered the world is idle and `run` returns at once. Chapter 94 tells that loop as phase 4 built it, on this
chapter's protocol.

---

**References.** Tanenbaum and Bos, *Modern Operating Systems* (4th ed., 2014),
chapter 1 on system calls and chapter 2 on blocking and processes. That is
this chapter seen from the kernel's side, and the book Quokka's own book is
modelled on. Axboe, *Efficient IO with io_uring* (2019), for submission and
completion queues as a modern kernel interface. Schmidt, Stal, Rohnert and
Buschmann, *Pattern-Oriented Software Architecture, Volume 2* (2000), for the
Proactor pattern. Goldberg and Robson, *Smalltalk-80* (1983), for a language
whose processes wait on I/O by blocking on semaphores that the virtual machine
signals.
