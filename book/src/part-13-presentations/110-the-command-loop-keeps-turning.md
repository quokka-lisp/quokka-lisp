# The command loop keeps turning

> *Where this fits.* Chapter 98 built the listener, and evaluated each form
> inside the command loop, in the command that handled Enter: while a form
> ran, no event was handled, no viewer ticked and nothing redrew. Chapter
> 104 made waiting cheap. This chapter moves each listener form into a
> process of its own, gives the screen a single owner that other processes
> post to, and teaches the page to send pointer presses, raw keys and
> animation frames: what a game and the next chapters' presentations need.

*Status: done, issues #148 and #149, step D of phase 5.*

## Why the form was in the command loop

Phase 4 put the listener's evaluation in the main process on purpose
(`docs/display.md`, decision 6). A form in a thread of its own would have
had to wait for the lines it reads, and waiting was a loop that yielded,
which kept the browser's world from ever going idle. One process with a
nested command loop for reading had neither problem. Its cost was that a
form computing for ten seconds froze every viewer for ten seconds, which
the Quokka Hop tutorial cannot live with: its game is meant to keep running
while you type at the listener beside it. Chapter 104 removed the reason,
so the form could move.

## One owner for the screen

Once two processes run code that draws, the records they draw into are
shared data, and the review after phase 4 (chapter 102) showed what that
costs. A thread
queued three thousand display notes while the main process flushed them,
and a few hundred went missing, lost between the line that took the queue
and the line that emptied it. Two ways out were on the table. One lock
around every operation on a record would pay for itself on every operation,
and a viewer could still see another process's half-made change. Or the
records could have one owner, as they do in almost every window system:
CLIM's event queue, Swing's event thread, a browser's main thread. We chose
the owner. Only the command loop, in the main process, makes, changes or
removes records; another process posts it a function to run:

```lisp
(defun post-to-command-loop (thunk &key (redisplay t))
  (let ((entry (cons thunk redisplay)))
    (do () ((let ((old (svref %posted-thunks 0)))
              (eq old (%compare-and-swap-svref %posted-thunks 0 old (cons entry old)))))))
  (%post-event)
  ;; Replay waits on the queue itself (`%replay-listener-form`).
  (%process-wake %posted-thunks)
  nil)
```

The queue is a list in a one-element vector, changed only by the atomic
compare-and-swap, so two processes posting at once lose nothing. The
command loop runs what was posted as it runs a command, and afterwards
draws every visible viewer again, unless every thunk it ran was posted with
`:redisplay nil`; then it only sends the page what changed. The last
wake is for the one time the main process waits for posts without waiting
for events, while a reload replays the listener's forms (chapter 129).
`call-in-command-loop` posts and parks until the thunk has run, for a caller
that needs its values.

Waking the command loop needed one primitive. It waits on the host for the
next event, `%await-event`, and only an answer from the host ends that
wait. `%post-event` gives it one, the event `(:posted)`, and the loop runs
everything posted before it waits again. If the loop is not waiting at that
moment, the primitive leaves a mark instead, and the loop's next
`%await-event` answers at once. That is the permit of chapter 104 once more,
and for the same reason: a post that falls between the loop's look at its
queue and its wait would otherwise be lost.

A rule that only the documentation states is kept only by people who have
read it. We wrote it down in phase 5 and used it in `open-viewer` and in
the drawing functions, and the review after phase 5 found that half the
exported functions did not obey it (#234). `close-viewer`, `redisplay`,
`set-layout`, `use-theme`, `define-ink`, `shade`, `focus-record` and
`(setf record-property)`, typed at the listener, ran in the form's thread
and changed records there, and nothing noticed: a form that added 4,000
text records to a viewer on the page while keys were being pressed left
3,995 on the page, and from the 3,138th on the page and the world disagreed
about what was where. The Hanoi tutorial's last exercise even tells the
reader to call `redisplay` from a process of their own.

Now those functions take themselves to the command loop. A small helper
runs a function at once in the command loop, or where there is no page at
all (a world at a terminal), and otherwise through `call-in-command-loop`:

```lisp
(defun %in-command-loop (thunk)
  (if (or (null *surface*) (%process-main-p (%current-process)))
      (funcall thunk)
      (call-in-command-loop thunk)))
```

`(setf record-property)` and `focus-record` go there only for a record that
is on the page, since a record being built, detached, is its builder's to
change. And the rule is enforced: every function that changes a record
(adding, inserting, removing or replacing one, writing text, setting an
editor's text) first asks, when the record is on the page or on its way
there, whether it runs in the command loop, and outside it signals an error
that names `post-to-command-loop` and `call-in-command-loop`, before it has
changed anything. So does a `flush-display` with something to send. Adding a record to the
listener's transcript from a form now says so, in the debugger, where
before it raced the command loop and sometimes lost.

## A form in its own thread

Enter now makes the entry's records, in the command loop, and starts a
thread to evaluate its text. What the thread prints goes to the listener's
stream, which keeps it and hands it to the command loop every twenty lines,
or when the thread reads, shows its values or ends; each handing is a
posted thunk that writes the text into the entry. When the thread reads a
line, for `read-line` or for the debugger's `0]` prompt, it asks the
command loop to show an editor for the line and parks until Enter in that
editor wakes it. When it ends, however it ends, it posts what is left: the
values, the package it leaves behind, and a new prompt.

Only the last of those posts draws the viewers again. At first every
posted thunk was followed by a redraw of every visible viewer, as a command
is, and the review after phase 5 measured what that cost (#235): with the
Tower of Hanoi open beside the listener, a form that printed 2,000 lines
drew the puzzle 97 times, once for every twenty lines. Writing lines into
the transcript changes nothing another viewer shows, so the listener posts
its output and its values with `:redisplay nil`, and the command loop then
only sends the page what changed. The end of the form is posted as before
and draws once, which is what a form that changed the puzzle's state
needs. A form still draws the viewers twice: at Enter, which is a command
like any key and after which Stop applies, and at its end. With the puzzle
open, `(+ 1 2)` there and back takes 24 ms natively, against 13 ms with the
listener alone, and the difference is the cost of drawing an unchanged
puzzle twice.

The debugger needed one change. In the terminal a background thread waits
for the console before it opens its session, so that two threads never
read the same keyboard (chapter 91). A debugger whose `*debug-io*` is the
listener is not using the console at all, and waited for ever; it now
waits only when it talks through the console.

A drawing made inside a form is built where the form runs, detached, and
only the attaching is posted. That made one more thing shared: the counter
that numbers records. Taking a number was a read and a write, and a switch
between them could hand two records the same identity, so it is now a
compare-and-swap too. It costs 22 steps a record, which the step benchmark
reported and we accepted.

## What the page sends

A game needs keys as they go down and up, not only the keys an editor's
table names; the next chapters need to know what was clicked; and a viewer
that draws every frame needs frames. The page now sends all three. A viewer
made with `:raw-keys t` said so on its record, and the page sent it every
key, `(:key-down ...)` and `(:key-up ...)`, unless an editor inside it had
the focus; since phase 6 a method for `key-down` is what asks for them
(chapter 122). A press or release over a record is `(:pointer :target id
:action :down :x x :y y :button b)`, the coordinates in the drawing's own
units inside a picture. And while a viewer whose display time is
`:every-frame` is on the page, the page sends `(:frame :seconds s)` at
every animation frame; the command loop calls `viewer-tick` on each such
viewer and draws it again. A world slower than the page would fall ever
further behind a queue of frames, so two frames it has not taken become
one, their seconds added.

A fraction goes as JavaScript writes it, `0.0167` or `1e-7`, which is what
the world's event reader and the host's merging of frames both read. At
first the page wrote it as Common Lisp writes a double, `0.0167d0`, so
that the full reader would read it as one. But the world reads events with
a small reader of its own since the speed work of chapter 120, and that
reader did not take the `d`, so every event with a fraction was dropped
without a word: no frame ever ticked, and a click on a presentation worked
only where both coordinates happened to be whole. Every test passed,
because the tests wrote their events by hand with whole numbers. The review
after phase 5 found it (#229); now the smoke test builds its events with
the page's own functions and fractional numbers, and the command loop says
on the error console when it drops an event it cannot read.

## What did it cost?

In Rust, one primitive and one check in `%await-event`. In Lisp, the
listener's evaluation and stream rewritten around the thread, the posting
queue, and the event fields. The test that shows the loop turning is short:
a form posts a function to the command loop and waits for its answer. When
forms ran inside the command loop, that form could only wait for ever.
Pointer motion, and an unused raw key falling through to a viewer's
command keys, wait for the commands of the next step.
