# A world that keeps itself

> *Where this fits.* Chapter 116 gave stores a journal, kept for the moment
> in a list in the world. This chapter gives the journal a home in the
> host's storage, adds a journal of every form the listener runs, and
> teaches the browser page to keep worlds: reload the tab, and the listener
> and everything its forms did are as they were. That is half of phase 5's
> gate, made exact in phase 6.

*Status: done. Built in the third sub-step of step G of phase 5 (#209),
and rebuilt around the listener's forms in step B2 of phase 6 (#219, #220,
#213, #223). The step allowance for a replayed form was added at the end
of phase 6 (#223), and the counter that numbers the entries was made safe
for two processes after it (#228).*

## No Save button

Until phase 5, reloading the page threw the world away. The page fetched
`world.qi`, the image the build made, every time, and the only way to keep
work was to download the world and serve the file again. `docs/design.md`
had decided something else: a world has no Save button, and saves itself
as you work, by snapshots of the whole world taken from time to time and,
between them, journals of what changed. The review after phase 4
(chapter 103) found none of it built (#145), and we chose to build all of it in phase 5 rather
than a snapshot alone, because without a journal "no Save button" is a
promise a crash can break.

## Two journals and a sequence number

A world writes two journals. The **listener journal** holds every form the
listener finishes: its text, the package it ran in and the one it left,
what it printed and its values as text, how it ended, and every answer the
host gave it while it ran. The **data journal** holds the transactions of
journalled stores that commands made, chapter 116's commands. Opening a
world loads its last snapshot and replays both: each form is evaluated
again, and each transaction is made again. It was not always two: phase 5
wrote a journal of definitions beside the data journal, its gate (chapter
121) added a third, which showed the listener's forms without running
them, and *The first journals* below tells how phase 6 came to these two.

Writing to a journal is a request to the host, as reading a file is, since
the journal lives in the host's storage. `%journal` sends the kind and the
entry; `%journal-entries` asks for every entry written since the last
snapshot.

Every entry carries a sequence number from one counter for both journals,
and the counter is kept in the world, so every snapshot holds the number of
the last entry it includes. Replay merges the journals by that number, so
that a store created by a `defvar` typed at the listener exists before a
command adds cards to it, and skips every entry whose number the snapshot
already has. That rule is what makes the checkpoint safe, below. A
listener form takes its number when it starts, not when it finishes: a
snapshot taken while the form runs then has the number and skips the
entry. That is the safe side: the snapshot holds what the form had done by
then, and running the whole form again on top of it would do the first
part twice.

Three kinds of process take numbers: a listener form's thread, the command
loop, and any thread a form starts that makes a transaction. The counter
was first a variable that each one read, added one to and wrote back, and
a process switch between the read and the write gave two entries one
number. Replay then skipped the second, as one the snapshot already had. A
test that takes 800 numbers in two threads, switched every 37 steps, got
734 different ones. The counter is now a vector of one, changed by
compare-and-swap (chapter 91), as a record's identity is (chapter 110): a
process that finds the counter changed under it tries again (#228).

The rest of the form is in the snapshot too, since its thread is a record
in the heap like everything else. A form is caught that way most often
while it waits: for a line it reads, or in the debugger, which reads its
answers through the listener. The world is then idle, so the page
checkpoints it. When we first built this, the reopened world showed the
line on the screen but took no keys at it, opened a new prompt under it,
and left the thread waiting for ever (#224). The cause was the listener's
`viewer-restarted`, the method the environment calls on every viewer when
it starts again, after a Stop as well as on a reopened world: it ended any
form still running, as a Stop must. Now it leaves a form's thread that is
alive to go on. On a reopened world the form waits at its line as it did,
and the line typed there is what it reads. After a Stop the thread was told
to end already, and its own end opens the new prompt, as any form's does.

One gap remains, which we leave for now. If the tab dies after the person
typed the line and before the next checkpoint, about a second and a half
later, the world opens from the snapshot that still holds the waiting form.
Replay skips that form's entry, since the snapshot has its number, so the
form asks for the line again, and the forms typed after it are replayed
before it ends (#311).

Nothing is written to either journal while they are replayed. The entry
being replayed is in the journal already, and whatever it does again is its
own effect, which the next replay makes again too. And a transaction made
while a listener form runs is not written to the data journal on its own
account, because replaying the form makes it again.

## The answers the host gave

Evaluating a form again only gives the same world if the form does the same
thing the second time. Most forms do, because a world is deterministic: the
machine has no clock, a slice ends where the host says and Lisp cannot
tell, and the only way out of a world is a request to the host (#35). So
what a form can see that might differ is exactly what the host answers it:
the time, a line a person typed at `read-line`, the text of a file `load`
read. A `(defvar *start* (get-universal-time))` replayed tomorrow would get
tomorrow's time, and a `(read-line)` would stop the reload to ask again.

So a form records the answers. While a listener form runs, its thread binds
`%host-answers` to a list, and every place that asks the host for something
a form can see goes through one function:

```lisp
(defun %host-answer (kind ask)
  (let ((answers %host-answers))
    (cond ((null answers) (funcall ask))
          ((eq (car answers) :record)
           (let ((answer (funcall ask)))
             (setf (cdr answers) (cons (list kind answer) (cdr answers)))
             answer))
          (t
           (let ((next (car (cdr answers))))
             (unless (and next (eq (car next) kind))
               (signal '%replay-diverged :kind kind)
               (error "replay asked the host for ~S, which the journal does not hold next" kind))
             (setf (cdr answers) (cdr (cdr answers)))
             (second next))))))
```

Recording, it asks the host and keeps the answer; replaying, it gives back
the next answer kept, and asks nothing. `ask` is a function rather than a
value so that a replay never makes the request at all. The clock (`%now`
in `threads.lisp`) goes through it as `:time`, its answer read from the
host's string of digits by a loop over the digits rather than by
`parse-integer`, which cost a game reading the clock every frame some
five hundred steps a reading (#256); a line read at the listener
as `:line`, and the text `load` reads as `:source`. `sleep` replayed
returns at once, since the time it would read afterwards is in the journal
too. This is the *record and replay* technique of deterministic replay
debuggers, such as Mozilla's rr, applied at the one narrow door a world
has.

If a replayed form asks for a kind of answer the journal does not hold
next, it is no longer doing what it did, and replay stops it there. A
`%replay-diverged` condition is signalled first, so replay can catch it
before the debugger would, and the entry is marked.

The answers do not cover a thread that a form starts and that outlives it,
and they do not cover events. A command run by a button changes the world
too, but threads interleave by slices whose length the page sets from the
clock, so replaying events exactly would need every slice boundary recorded
as well. What a command changes is kept by a journalled store or by the
next checkpoint (`docs/design.md` gives the reasoning).

## A form that does not come back

Replay runs each form in a thread of its own, with its output thrown away,
since the listener shows what the journal holds and not a second copy.
While the form runs, the main process runs what the form posts to the
command loop, and nothing else: a form that opens a viewer waits for the
command loop to place it, and the main process is the command loop.
Chapter 129 tells how we found that out. Three things can keep a form from being run again. It may not have finished
the first time, because Stop ended it, in which case its effects were
partial and repeating them would be a guess. Its replay may have diverged.
Or its replay may not end. The first two are shown in the listener as they
were, with a note under the entry saying that it was not run again and
why, and *Run Again* in the listener's command bar runs the marked entries
in order, as if they were typed.

A replay that does not end was the worst case before phase 6 (#223). The
world started replaying as it opened, before the screen showed anything;
Stop restarted the environment, and the environment started by replaying
the same entry. One bad entry took away a world. Now the world moves its
sequence number to an entry before running it, and remembers which entry is
running. Stop then starts the environment again past that entry, which
says on the console which entry it gave up and shows it marked. If even
that fails, the start page offers *Open without replaying*, which opens the
last snapshot and drops the journals written since, after asking.

## A form that does not end

Stop needs a person at the keyboard, and a world that opens on its own
should not. So each replayed form also runs under a **step allowance**: its
thread may run a hundred million of its own steps, about five seconds in a
browser, and the machine ends it when they are spent. The entry is then
shown marked, with the note *it did not end within 100,000,000 steps*, and
*Run Again* runs it with no allowance. Replay goes on with the next entry.

For most of phase 6 the allowance was written into `docs/design.md` and not
built, because we could not say how a world should measure it. The machine
counted steps only for a slice, the stretch of work the host asks for
between two looks at the page, and a slice's budget is the host's business:
Lisp is never told how much of it is left (rule 4, chapter 2). We had three
choices. A time limit from the host's clock was the simplest, but a form
would then be given up sooner on a slow phone than on a fast laptop, and the
same world would open differently on the two. We could also have left Stop
as the only way out. We chose the third, which cost the most to build: the
machine counts, for each process, the steps that process itself runs.

The count lives in the process object, in a slot called `ALLOWANCE`. It is
nil for a process with no allowance, the number of steps left for one that
has one, and t once they are spent. At every step the machine takes for a
process, it does this (`vm.rs`):

```rust
fn count_allowance(&mut self, running: Value<'h>) {
    let Some(left) = self.mc.slot(running, crate::process::ALLOWANCE).as_fixnum() else {
        return;
    };
    if self.mc.slot(running, crate::process::MAIN) != Value::NIL {
        return;
    }
    if left > 1 {
        let fewer = Value::fixnum(left - 1).expect("a smaller count is a fixnum");
        self.mc.set_slot(running, crate::process::ALLOWANCE, fewer);
    } else {
        self.mc
            .set_slot(running, crate::process::ALLOWANCE, Value::T);
        crate::process::tell_to_end(self.mc, running);
    }
}
```

`tell_to_end` is what `terminate-thread` calls (chapter 91). The process is
not stopped on the spot. At its next safe step it unwinds to its base and
runs its cleanups on the way, so a form given up in the middle of taking a
lock lets the lock go. A process with no allowance pays for one slot read a
step.

Because only a process's own steps are counted, the count does not depend
on how the host cuts the run into slices, or on what other threads do in
between. A test runs the same counting loop twice, once alone and once
beside a thread that does nothing but yield, and both get exactly as far.
Lisp gets two primitives: `%process-allow-steps` gives a process an
allowance, and `%process-allowance-spent-p` asks whether it ran out. Nothing
answers how many steps are left, for the reason rule 4 hides the slice
budget: a program that could watch the count fall could do something
different as it falls, and then the count would no longer be the same on
every run.

The thread that `%replay-listener-form` starts for the form gives itself
the allowance, as the first thing it does:

```lisp
(thread (make-thread (lambda ()
                       (%process-allow-steps (%current-process) allowance)
                       (unwind-protect
                            (setf (car result) (%replay-form text package answers))
                         (setf (svref finished 0) t)
                         (%process-wake %posted-thunks)))
                     :name "replaying a listener form"))
```

We first wrote it the other way round: the main process made the thread
and then gave it the allowance, on the belief that the new thread could not
run before the main process waited for it. That was wrong. The scheduler
switches processes when a slice ends, and a slice could end between the
two calls, so the thread sometimes ran up to a slice of steps before its
count began. Where a form was given up then depended on the host's slice
size after all. The test that compares a lone thread with one beside a busy
neighbour caught it later the same day, when an unrelated change moved where
its slices ended and the lone thread got 285 more turns of its loop than
the other. Set from inside, the count starts at the same instruction of the
thread's own code on every run.

A thread that the form starts gets an allowance of its own, as large as what
the form has left. Without that, `(join-thread (make-thread (lambda ()
(loop))))` would keep replay waiting for ever: the form's thread waits,
which costs it no steps, and the thread it waits for loops without one.

The new slot changed the layout of a process object, and with it the image
format, from 12 to 13. A world saved before the change cannot be opened by
the new machine; as the start page says, that is the price of a format
change until worlds can move to a new format through their source (#145).

## The checkpoint

A journal grows, so the page checkpoints. When something has changed, the
page asks the world for an image, loads it back into a second machine to
check that it is whole, writes it beside the current snapshot, and makes it
the current one by rewriting a small file that names it. Only then does it
drop the journal entries it had taken before the image was made. If the tab
dies before the switch, the old snapshot and the whole journal are as they
were. If it dies between the switch and the trimming, the journal still
holds entries the new snapshot has, and the sequence numbers tell replay to
skip them.

A checkpoint is not free. For a fresh world of 5.3 megabytes, making the
image takes 11 milliseconds and loading it back 32, about three frames of
a page that wants to draw sixty a second, and both grow with the world. So
the page waits until the world has been idle for a second and a half: each
change pushes the moment back, which is the technique called a *debounce*,
and the person's pauses pay for the checkpoints. A debounce alone has a
flaw, which the review after phase 5 found (#221): it never fires while
changes keep coming. A tile that is drawn every frame, as phase 8's game
will be, posts an event every sixtieth of a second, and its world was never
checkpointed while the game was on the screen. So a checkpoint is also due
at the latest thirty seconds after the first change it would save, which
is what lodash's `debounce` calls `maxWait` (`checkpoint.js`). The image is
still made between two slices on the page's thread, but it is loaded back
in a worker, a thread of the page's own with a machine of its own
(`verify-worker.js`), so the frames do not wait for the larger part. The
worker is started at the first checkpoint, so a world kept nowhere never
loads a second machine, and one that cannot start, or does not answer
within thirty seconds, is given up and the page checks the image itself,
as it always did: a check that never ended would stop every checkpoint
after it. A checkpoint as the tab is hidden or left, below, is checked on
the page too, since a hidden page may be frozen before a worker answers. A
checkpoint that fails is tried again after the next pause, or thirty
seconds later, never at once, or a game would try one every frame.

The journals are written as the world writes entries, so a tab that dies a
second later loses nothing. They were first written whole each time, every
entry since the snapshot for each new one, so an entry cost more the longer
the session ran; now each entry is appended (`append` in `worlds.js`).
The browser still copies the file into a temporary one and moves it back,
which is what makes each write all or nothing, but the page no longer
joins and sends the whole journal. The checkpoint writes the journals whole
once, with only what the new snapshot does not hold, in the same queue as
the appends, and its text is taken when it is queued: so an append queued
before it lands first and is overwritten, and one queued after it adds
only its own entry.

A write can fail: the browser's storage is full, or another tab's start page
deleted the world while this tab had it open. The page first had one promise
chain for its journal writes and nothing to catch a rejection, so one failed
write left the chain rejected, every later write was skipped, and every
checkpoint failed as it waited for the chain; the only sign was a line in the
console, which a person never sees (#222). Now a failure is caught where it
happens, every write after it writes the files whole from the entries the
page keeps, and the bar says what is at stake beside the world's name: "Not
kept since 14:02: the browser's storage is full. Download keeps a copy." A
checkpoint that finds the world's files gone says the same at once, since
the entries already appended went with them. The note stays until a whole
write succeeds, because until then the work of the session exists only in
the tab, and Download is the one way left to keep it. Only a whole write
may take it away: our first version let any write that succeeded hide it,
and the review found that an append queued before the failure, landing
after it, added its entry behind the gap and hid the note while the gap was
still there.

The page also checkpoints when its tab is hidden or closed (`pagehide`, and
`visibilitychange` to hidden). The browser need not let that write finish,
so it promises nothing, but most worlds then open from a fresh snapshot
with nothing to replay. A checkpoint never interrupts a running form; it
waits for the world to be idle.

## Worlds in the browser

The page keeps its worlds in the Origin Private File System, a file system
each site gets of its own, with no prompt and no files the person sees. On
load it opens the world that was open last; with none, it makes the first.
A **Worlds** button opens the start page, which lists the worlds with their
sizes and when each was last opened, and offers New, Upload, Open, Open
without replaying, Download and Delete. It also says, honestly, that a
change of Quokka's image format may make an old world impossible to open,
until worlds can move to a new format through their source (#145's
decision). The page asks the browser not to evict its storage under
pressure, with `navigator.storage.persist()`.

One small thing went with it. A form after `#` in the address is run in the
listener, which is how the tests drive the page; with worlds kept, a crafted
link could have run a form in someone's own world. Such an address now opens
a new world that is kept nowhere.

## Testing the storage

For a long time nothing ran the code in this chapter's page half. The
browser smoke test opens the page in a headless Chrome with *virtual time*,
a mode in which the browser runs its timers as fast as it can and stops
when it has nothing left to do, which makes a test quick and repeatable. It
does not wait for the file system, so the page never started with storage
under it, and every page the test opened had a form in its address, which
keeps the world nowhere. The review after phase 5 counted every persistence
fault it found in the part nothing ran (#226).

So the storage left the page's inline script for a module of its own,
`worlds.js`, which takes the directory it keeps worlds in as an argument and
touches nothing else of the page. The page keeps the timing (when a
checkpoint is due, what the world is doing); the module keeps the files: the
list of worlds, making and deleting one, the entries since the snapshot, the
one queue their writes go through, the order of a checkpoint's writes, and
whether the files are whole.

`scripts/storage-test.mjs` runs the module in Node, against a stand-in for
the browser's file system kept in memory, with just what the module uses:
directories, files, and writables that write to a copy and move it into
place on `close`, as the browser's do. Every operation on it is counted, so
the test can make the Nth one fail. It runs a session of entries and two
checkpoints, 104 operations, and then runs it again 104 times, each time
stopping the "disk" at the next operation, as a tab that dies does, and
opening the world that is left: it must open, no journal may be torn, and
every entry whose write had finished must be there, in the snapshot or the
journals. Then it runs the session again with one operation failing as a full
disk fails, and checks that every entry reaches the disk in the end and that
the trouble said in the bar is taken back. A last part has one tab delete the
world another has open. To see that the crash test can fail, we swapped two
lines of the checkpoint, so that `meta.json` named the new snapshot before it
was written; the test stopped at operation 51 with a world that did not open.

The first run found a fault of its own. A tab that dies while it makes a new
world can leave an empty `meta.json`, since a file exists as soon as it is
asked for and is filled only when its writable is closed. The start page
read every world's `meta.json` with `JSON.parse` and nothing around it, so
one empty file made the start page fail for good, and with it every world.
Such a world, which was never finished, is now left off the list.

The browser is still the only place the module meets the real file system,
so `scripts/smoke-reload.mjs` opens the environment with storage in a
headless Chrome without virtual time, in real time. It drives the browser
over the *DevTools protocol*, the messages a browser's developer tools send
it, through a pipe: Chrome reads commands on one file descriptor and answers
on another, each a JSON text ended by a NUL, so the script needs nothing but
Node. It types a form, waits until the form has left the journal for a
snapshot, types another, and as soon as that one is appended crashes the
tab, which the protocol can ask for. It first reloaded the tab, and the
review found two faults in that: the old page could still answer, and be
typed into, before the reload replaced it, and a page that is left
checkpoints as it goes, so the second form might have come back from that
snapshot and never from the journal. A crashed tab is told nothing, as a
tab whose browser is killed is not. A new tab then opens the world and is
asked for both values.

## The first journals

Phase 5 built three journals, and none of them evaluated a listener form
again. A **definitions journal** held each definition the person installed
at the listener, as its text and package, and replaying it loaded the text
again, so a definition came back with its source. A form was journalled
only when it began with one of eighteen defining operators, `defun`,
`defvar`, `defclass` and the rest. We chose that because replaying any
other form, a `store-add` typed at the listener say, would do again what
the data journal already held. Phase 5's gate then added the listener
journal, holding what the listener had *shown*, as text, to be put back on
the screen and never evaluated (chapter 121).

The review after phase 5 (#211) found what that left out. A `defun` inside
a `progn` or a `let` was not journalled, nor a person's own defining macro,
nor any `setq`, `push` or `export`. After a reload inside the second and a
half before a checkpoint, the listener showed `(setq *x* 2)` and its value
`2`, and `*x*` was 1 (#220): the screen stated what the world did not hold.
The data journal had a fault of the same kind the other way round. Quokka
Hop's `(defvar *settings* (store-add ...))` was journalled as a definition,
and the `store-add` inside it as a transaction, so replay added the
settings twice (#213).

We considered the narrow repair, journalling a form whenever a definition
was recorded while it ran. It closed the gap for definitions and left
`setq` on a `defvar`, which is how a beginner following Practical Common
Lisp works. Journalling every form was the third way `docs/design.md` had
kept for research, and the host's answers made it sound. Two other ways of
handling a form that asked the host something lost on the way: asking the
host live during replay lets a reload hang on yesterday's question, and not
replaying such a form loses a `defvar` that read the clock. The definitions
journal is no longer written; one a world still has is replayed, so a world
kept before phase 6 still opens. An entry names the package its text was
read in, and one whose package the world no longer has is not replayed and
says why. It was first read in whichever package was current, which
quietly defined a different symbol (#228).

## What did it cost?

In Rust, two host requests and the browser host's journals in memory,
which the page reads and writes; phase 6 added none. In Lisp,
`journals.lisp`: the sequence numbers and replay when the environment
starts; in `listener.lisp`, the entry each form writes, the replay of one
form in a thread and *Run Again*; in `threads.lisp`, `%host-answer`. In the
page, the checkpoint's timing and the start page; in `worlds.js`, the
files, the journals' writes and the checkpoint's order, with
`storage-test.mjs` and `smoke-reload.mjs` to test them. The tests in
`crates/quokka-wasm` give a fresh world the journals another world wrote,
as the page does after a crash: a `setq`, a clock read and a line read come
back with the values they had and no journal entry written twice, a form
that does not end on replay is given up by Stop, and a form stopped the
first time comes back marked and runs when *Run Again* is given.

Opening a world now costs the time its forms took since the last
checkpoint, less their waiting. Checkpoints keep that short.
