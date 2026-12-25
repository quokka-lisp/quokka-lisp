# A screen the world does not own

> *Where this fits.* Phases 0 to 3 built a Lisp that runs in a browser tab
> and talks to a person through a console: a line of text in, a line of
> text out, and since chapter 89 a debugger in the same terminal. Phase 4
> gives the world a screen. This chapter is the plan for the whole phase,
> the protocol between a world and the page that shows it, and the first
> piece of it to be built: a host that can leave a request waiting, so
> that a world can wait for a person without costing anything.

*Status: the plan is issue #134 and `docs/display.md`, steps A and C
(#135, #137), done. The rest of the phase is chapters 95 onwards. Later
chapters changed three things this one describes, and it tells both: chapter
104 made waiting in Lisp park, chapter 110 moved a listener form into a
thread of its own, and chapter 114 gave the protocol a writer and a reader
of its own. Stop was changed again after phase 5 (#249) and in phase 6
(#298).*

## What the gate asks

Phase 4's gate is one sentence: *edit and evaluate a form in the browser*.
The dev console page has evaluated forms in the browser since chapter 31,
so the sentence must mean more than that, and the design says what. The
form is in a **viewer of live text**, the listener, where every earlier
form stays editable and every result stays on the page; and what the
person sees is drawn by Lisp, through a **display protocol**, by a
**renderer** in the page that does as it is told. The dev console is a
text box and a `<div>` that JavaScript appends to. Nothing in it can be
changed from inside the world.

The three tutorials in `docs/tutorials/` show what has to follow. A Tower
of Hanoi draws disks and moves them when you press a key; a Rolodex has a
list, a search field and an editor; a platform game draws every frame and
plays sounds. None of them is phase 4's work, but each of them will be
written with what phase 4 builds, so phase 4 has to build it in their
shape: output that is a tree of objects the world owns, viewers that
redraw from their model, keys that are bindings to commands, layout that
the world decides.

## Who draws what

The rule that has held since chapter 1, Rust below the primitive table and
Lisp above it, decides most of the plan. A person must be able to change
how anything looks from inside the world: the colour of a prompt, what a
key does, where a viewer goes. So all of that is Lisp. What is left for the
page is what only the page can do: put text on the screen, take keys and
clicks, and let the browser do the things it does well, such as editing
text with its caret, selection, spelling and input methods.

So a program writes to a stream, as Common Lisp programs always have, and
what it writes becomes **output records**: objects in the world, in a tree
for each viewer, each with a number that names it. The world sends the
page **messages** describing the records, and what changed in them; a small
renderer turns messages into the browser's page and remembers only which
record each piece of the page is. What the person does comes back as
**events**. Messages and events are the display protocol. CLIM, the Common
Lisp Interface Manager of the early 1990s, worked in the same way: output
records in Lisp, and a backend that draws them on whatever screen there is.

`docs/display.md` records thirteen decisions about it, and three of them
shape everything after them.

The first is what a message is. We chose **S-expressions**, the same
notation as the language, in both directions: the world writes a message
as its printer would, and the page reads it with a small reader of its own
in `sexp.js`; an event is the reverse. JSON would be faster for the browser
to read, but the world would need a second notation, and a person reading
the protocol in a debugger would have to read that one too. SLIME, the
Emacs environment for Common Lisp, has talked to Lisp in S-expressions over
a socket since 2003, for the same reason.

When this chapter was written, the world wrote each message with its own
printer, under `with-standard-io-syntax`, and read each event with its own
reader, with `#.` turned off. The printer and the reader handle every kind
of object Lisp has, and the protocol carries only integers, doubles,
strings, keywords and lists of them. Chapter 114 measured what the
difference cost: three small messages took three milliseconds to write,
and reading a key's event took 3.3 of the 28 milliseconds the key cost
natively. So each now has a small writer or reader of its own in the
library, `%wire-text` and `%read-event-text`, which handle just those kinds.
An event with anything else in it is no event at all, and nothing in one is
ever evaluated. The notation is the same as before.

The second is that the **browser edits text and the world keeps it**. A
text area in the page is edited by the browser itself; every change is
sent to the world as an event, and the world keeps the text. The keys the
world wants, such as Enter to evaluate, are announced to the page in
advance, because the page has to decide at once whether the browser may
act on a key and cannot wait for the world's answer.

The third is where the person's input is waited for. The environment's
top level is a **command loop**: wait for an event, do what it asks, send
what changed, and wait again. Waiting for the person is always the same
thing, the main process asking the host for the next event. As phase 4
built it, a form the listener evaluated ran inside that loop, in the
command that handled Enter, and a form that read input, `(read-line)` or
the debugger's prompt, ran the same loop inside itself until its line
arrived, which is how Genera's listener read. Phase 5 revised the decision
(`docs/display.md`, decision 6). Since chapter 110 each listener form runs
in a thread of its own, and a read in it asks the command loop to show an
editor for the line and then waits until Enter wakes it. The end of the
next section says why the first design was chosen, and what removed the
reason for it.

## Waiting without spinning

A world asks its host for things with **host requests** (chapter 31): a
primitive leaves a request in the heap, the machine stops, and the host
answers between slices. Two new primitives use it. `%display` hands the
host a message and is answered at once. `%await-event` asks for the next
event, and is answered when there is one:

```rust
            let wanted = usize::from(kind != "%AWAIT-EVENT" && kind != "%CURRENT-TIME");
            if args.len() != wanted {
                return Some(self.fail(EvalError::WrongArgumentCount {
                    name: kind,
                    wanted,
                    got: args.len(),
                }));
            }
```

Every other request primitive takes one string, such as a file's name or
the text to write. `%current-time`, which asks the host for the time, also
takes nothing; it came with chapter 104, since the machine has no clock of
its own.

Until now every host answered every request it saw, at once, and saw them
one at a time: `host::pending` shows the running process's request first,
then the others' round the ring of processes (chapter 90). A host that does
*not* answer `%await-event` until someone presses a key would then be stuck
looking at it, and a thread that wanted to `%display` something in the
meantime would wait behind it for ever. So the host can now ask for the
whole list, `host::waiting`, and answer one request by its place in it,
`host::answer`. The list is good until the next slice runs, which is all a
host needs, since it answers between slices.

The browser host goes through the list and answers what it can:

```rust
    fn reply(&mut self, request: Request) -> Option<Result<Option<String>, HostError>> {
        Some(match request {
            // Both go to the page's console strip; in the environment the
            // listener binds `*error-output*` to itself and shows it there.
            Request::WriteConsole(text) | Request::WriteError(text) => {
                self.output.push_str(&text);
                Ok(Some(String::new()))
            }
            Request::Display(message) => {
                self.messages.push(message);
                Ok(Some(String::new()))
            }
            Request::ReadSource(name) => Err(HostError::NotFound(name)),
            // A page has no disk to write to; a file leaves by a download.
            Request::WriteSource(name, _) => Err(HostError::Denied(format!(
                "{name}: a world in a browser writes no files"
            ))),
            // The page has no console: the end of the input, as for any
            // host with nobody at one (#131). The environment's listener
            // is the console in the page, through its own stream (#141).
            Request::ReadConsole(_) => Ok(None),
            Request::CurrentTime => Ok(Some(now().to_string())),
            // A sleeping process waits until its time; the page asks when
            // that is (`next_timer`) and runs the world again then.
            Request::Timer(deadline) if now() < deadline => return None,
            Request::Timer(_) => Ok(Some(String::new())),
            // ... the two journal requests ...
            // A computation being stopped is given no event: an event is
            // the person's, and is for what runs after the Stop (#249).
            Request::AwaitEvent if self.stopping.is_some() => return None,
            Request::AwaitEvent => match self.events.pop_front() {
                Some(event) => Ok(Some(event)),
                // The environment waits for the person; the read-eval-print
                // loop has nobody to wait for, and is told so.
                None if self.doing == Doing::Program => return None,
                None => Ok(None),
            },
        })
    }
```

Phase 4's host answered the console, the display, a source file and the
event. The clock and the timers came with chapter 104 and the journals
with chapter 117. The line that gives no event to a computation being
stopped came with the change to Stop told below.

`None` leaves a request waiting. When every process is waiting on the host
and nothing on the list can be answered, the world is **idle**: there is
nothing a slice could do. `run`, which the page calls from a timer, then
returns false at once, and the page stops calling it until the person does
something, or until a sleeping process's timer is due; posting the event
and calling `run` again wakes the world. An idle world costs the computer
nothing, which matters on a laptop's battery and in a background tab.

This was the reason phase 4 kept the listener's forms in the command
loop's own process. Waiting in Lisp, as the threads of chapter 91 waited
for a lock or a channel, was then a loop that yielded: a waiting thread was
still runnable, so a world with one in it was never idle. That was a fine
price in a terminal, where a person waiting at a prompt has the whole
computer anyway. In a page it would have meant a tab using a whole core
while nobody touched it. Waiting on the host was the one kind of waiting
the machine could see, so the environment waited only that way, and a
form that read a line ran the command loop inside itself instead of
waiting in a thread of its own.

Chapter 104 changed what waiting in Lisp is. A process that waits for
another now parks: the scheduler passes it over until whoever makes the
thing happen wakes it, so a world whose threads are all waiting is idle
too. With the reason gone, chapter 110 moved each listener form into a
thread of its own, which is why `docs/display.md` records decision 6 as
revised. The command loop still waits for the person only on the host.

## Starting a program, and stopping one

The page used to give the world a line at a time, through the
read-eval-print loop of chapter 40. Now it can also `start` a function by
name, which runs until it returns: the environment's command loop, once
there is one. And the page's Stop button, which used to abandon the line
that was running, now abandons whatever the program was doing and starts
it again, with an event that says so:

```rust
    pub fn interrupt(&mut self) {
        if self.doing == Doing::Nothing || self.stopping.is_some() {
            return;
        }
        vm::end_background_processes(&mut self.heap);
        if self.program.is_some() {
            self.events.retain(|event| !is_input(event));
        }
        if vm::begin_winding_down(&mut self.heap) {
            self.stopping = Some(vm::WIND_DOWN);
        } else {
            self.stopped();
        }
    }
```

`stopped`, which runs once what was running has been let go of, puts
`(:interrupted)` at the front of the events and starts the program again,
or, for a line, prints `; interrupted`.

The first version was four lines long, and each line since was added when
a Stop turned out to leave something behind. It dropped the running
computation where it stood, `vm::recover`, so an `unwind-protect` cleanup
never ran, and a runaway loop inside a lock left the lock held for the life
of the world (#173). So Stop tells the main process to end, as
`terminate-thread` tells a thread, so that it unwinds with its cleanups,
and drops it only if that takes more than a million steps. Then a thread
that a form had started and that ran for ever kept the page busy after the
Stop, with no way left to end it (#195), so every other process is told to
end as well.

That million steps was first run inside the call from the Stop button, by
a function called `vm::stop`, and the review after phase 5 (#211) read
three things wrong with it (#249). Fifty slices in one JavaScript call
froze the page while they ran, which is what rule 4 is there to prevent.
The background threads went on taking their turns, so with five busy
threads the form's cleanups got a sixth of the million steps. And every
request was answered, so a background thread reading the console could
take a line typed for the next prompt. Now Stop only asks.
`begin_winding_down` tells the main process to end and sets a flag in the
heap, and the page's next calls of `run` do the winding down in their
ordinary slices. While the flag is set the scheduler runs only the main
process and the host sees only its requests, and the page gives it no
event, since an event is the person's and belongs to what runs after the
Stop. The winding down ends when the main process halts, when the million
steps are spent, or when it waits for something only the person can give.
A test stops a form whose cleanup takes 400,000 steps beside five threads
that never end: the cleanup finishes, and the threads end after it.

The third came in phase 6 (#298). A test pressed Stop at moments swept
across the first fifty thousand steps after an Enter, and between about
25,000 and 34,000 the world was busy for good afterwards. The Enter was
still in the host's queue, behind an edit the command loop was handling:
Stop ended the edit, the restarted command loop read the Enter, and the
endless form started with no Stop left to end it. The person pressed Stop
after Enter, and meant the form. A terminal has the same problem with keys
typed ahead of a Ctrl-C, and POSIX answers it by flushing the input queue
when the interrupt character arrives, unless the terminal is told not to
(`NOFLSH`). We did the same: a Stop throws away the keys, edits, presses,
clicks and drops the world has not read. A new size, a frame and an
uploaded file are kept, since they ask for no work the person wanted
stopped. The text of an edit thrown away is not lost from sight for long,
because the command loop redraws everything after a Stop, and the page
shows the editor's text as the world has it.

Starting again loses nothing a person can see, because everything the
command loop knows is in the heap, in its records and viewers; only the
computation that was running is gone. A better interrupt would stop the
running form in the debugger, as Ctrl-C does in SBCL. That needs the
machine to break into a process between two instructions and run a
function there, which chapter 90 designed and nobody has built, so this
is recorded as provisional.

The tests drive the same object the page drives, natively. One starts a
small program that shows each event it is given, upcased, and checks that
the world is idle before the first event, that two events come back as two
messages in order, and that the program's end ends the run:

```rust
#[test]
fn events_wake_the_world_and_messages_come_back() {
    let mut q = echo();
    settle(&mut q);
    q.post_event("hello");
    assert_eq!(settle(&mut q), "HELLO");
    q.post_event("one");
    q.post_event("two");
    assert_eq!(settle(&mut q), "ONE\nTWO");
    q.post_event("stop");
    settle(&mut q);
    assert!(!q.busy(), "the program returned");
}
```

Another has a thread display a message while the main process waits for
an event, which is the case `host::waiting` exists for.

## What did it cost?

Two primitives, two kinds of request, the two functions that list and
answer waiting requests, and the browser host's new loop. No Lisp: what uses the requests
comes in the next chapters. Planning found one thing the design had
promised for phase 4 that phase 4 does not need: weak references, which
`docs/design.md` had placed here "with the output records that first need
them". Records are reached from their viewers, and nothing in this phase
looks records up from anything else, so weak references wait for the
first thing that does.
