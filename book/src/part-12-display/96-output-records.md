# Output records

> *Where this fits.* Chapter 94 planned a protocol in which the world keeps
> what is on the screen as objects and tells the page what changed, and
> chapter 95 made streams a class a program can define. This chapter builds
> the world's half: output records, the stream that makes them, the queue
> of messages that describes them, viewers that draw themselves again, and
> the command loop that waits for the person. The next chapter draws all of
> it in a browser.

*Status: done, issues #138 and #139, steps D and E of phase 4. Later
chapters changed parts of it: chapter 101 how grown text is sent, chapter
110 where a form runs and waits for its input, chapter 111 which record survives a
redraw, chapter 114 how messages are written and events read, and chapter
121 how a record moves. This chapter tells what is there now, and what was
built first.*

## Records

When a program writes `(format t "~D cards" 3)` to a viewer, what it writes
becomes an object in the world: a **text record**, holding the string
`"3 cards"`, inside a **block record** that holds the viewer's contents,
inside the viewer's own record. Each record has a number, its identity,
which no other record on the page has at the same time, and that number is
all the page knows it by. CLIM, the Common Lisp Interface Manager, called these
*output records*, and our records are CLIM's in spirit: the record tree is
the truth about what is on the screen, and the screen is drawn from it.

Phase 4 built four kinds. A text record is a run of text in one style. A
block holds other records stacked downwards. An editor holds text the person
edits, and a viewer record is the root of a viewer's tree. They are CLOS
classes in `QUOKKA-UI`, so that later kinds could be their subclasses, and
they were: the shapes and drawings of chapter 100, the presentations of
chapter 112, a record that also knows the object it shows, the tiles,
frames, buttons and menus of the same chapter, and the tables of chapter
123.

Writing makes records through a Gray stream, `record-stream`, which appends
text records to a block. It extends the last text record when the style has
not changed, so the seven writes `format` makes for `"~D cards"` become one
record, and starts a new one when it has:

```lisp
(defmethod stream-write-string ((stream record-stream) string &optional (start 0) end)
  (let ((end (or end (length string))))
    (when (< start end)
      (%extend-text (%stream-run stream) string start end)
      (let ((newline (position #\Newline string :start start :end end :from-end t)))
        (setf (%stream-column stream)
              (if newline (- end newline 1) (+ (%stream-column stream) (- end start)))))))
  string)
```

Styles and inks are names. A text style is CLIM's triple of family, face and
size, `(:fixed :bold nil)`; an ink is a name the theme gives a colour,
`:accent` or `:error`. `(with-ink (stream +error+) ...)` writes in the error
colour, and the world never says which colour that is: a dark theme makes it
lighter, a light one darker.

## Telling the page

The page has to learn about every record and every change, and the obvious
way, a message each time something changes, is wasteful in an instructive
way. `format` writes a line a few characters at a time; a message for each
write would describe the same record over and over, and each would be a
host request, a stop of the machine. So a change does not make a message.
It makes a *note* in a queue: this record was added there, this one's text
changed. When the queue is flushed, at the end of each event or when a
program calls `finish-output`, each note becomes a message written from the
record as it is *then*. A record added and then written to a hundred times
is sent once, with all its text.

That rule shaped the protocol itself. We first wrote insertions as
`(:insert parent index node)`, a position among the parent's children, and
found the case that breaks it: a record inserted and then removed before
the flush. The page never hears of it, but the positions of everything
inserted after it were counted with it in place. So an insertion now says
which sibling it goes in front of, worked out at the flush from the tree as
it is then, and the renderer cannot be told a position that is out of date.

The messages are written as text by a small writer of their own,
`%wire-text`, which knows only what the protocol carries: integers,
doubles, strings, plain keywords, `t` and `nil`, and lists of them. It
reads no printer variable, so nothing a program binds, `*print-base*` or
`*package*`, can change what the renderer reads:

```lisp
(defun flush-display ()
  (when %display-queue (%check-command-loop "Sending what changed"))
  (let ((messages (%take-messages)))
    (when messages
      (%display (%wire-text messages)))
    messages))
```

The check on the first line refuses a flush from any process but the
command loop's, which chapter 110 made the only owner of the screen. When
this chapter was written, the messages were printed by the world's own
printer, `prin1-to-string` under `with-standard-io-syntax`, which kept a
program's bindings out just as well. The speed work of phase 5 measured
what that cost: three small messages took three milliseconds, as much as
everything else a key at the Tower of Hanoi did apart from drawing it again.
Chapter 114 replaced the printer with `%wire-text`, which writes those few
kinds of value the way the printer did and hands anything else to the
printer.

A test shows the result. A block is added to a viewer, three cards are
counted in the default style and some dim text after them, and the flush
sends one message, describing the block and both runs:

```text
((:APPEND R1 (:BLOCK R2 NIL (:TEXT R3 NIL "3 cards") (:TEXT R4 (:INK :DIM) " (dim)"))))
```

(The test renames record numbers `R1`, `R2` in the order they appear, since
the real numbers depend on how many records the world made before.) Writing
more dim text afterwards sends only what the page lacks,
`(:APPEND-TEXT R4 " more")`, and a flush with nothing changed sends nothing
at all. When this chapter was written, the second flush sent the record's
whole text again, `(:SET R4 :TEXT " (dim) more")`, and a listener flushed
after every line sent its whole transcript each time. Chapter 101 gave a
text record a note of how much of its text the page has, and the message
that sends only the rest.

## The code that drew it

A right press on anything a program drew opens a menu that ends with *Show
the code that drew this*, and mock-up 03 of the environment's design shows
why that is worth having: you right-click the listener's prompt and land in
the method that prints it, change it, and the next prompt is different.
That needs every record to remember which function made it, from the
start; added later, it would mean going back through every record-making
path.

The record looks for it when it is made, on the stack: the innermost
function that is not part of the output machinery. Chapter 86 made every
frame keep its call, and `%frames` reads them all, but as a list, one cons
per frame, which is too much to pay per record. So there is a primitive,
`%frame-callee`, which returns what one frame called without making
anything, and the record walks outwards with it:

```lisp
(defun %drawing-function () (%drawing-function-from 1))

(defun %drawing-function-from (i)
  (if (> i 64)
      nil
      (let ((callee (%frame-callee i)))
        (cond ((null callee) nil)
              ((%drawing-function-p callee) callee)
              (t (%drawing-function-from (+ i 1)))))))
```

The machinery is anything named in the standard's package or in one of
Quokka's own system packages. `format`, `write-string` and the record
stream's methods are passed over, and the first function a person wrote,
or the environment's own `listener-prompt`, is the one kept. An anonymous
function never counts, since the definition around it is the one to show.
A method counts when its generic function does, and also when it is a
method on one of the system's generic functions specialised on one of the
program's classes, such as the Tower of Hanoi's `display-viewer` method on
`hanoi-viewer`. The exception is a method on a Gray stream's generic
function, which is how text arrives on a stream rather than what the text
says. The walk stops at 64 frames, which keeps it bounded (rule 9) on a
deep recursion.

The menu entry asks the record for its function, or the nearest record
around it that has one, since the platform's own records (a frame, a menu)
keep none, and shows that function's definition in the inspector, which
shows its source (`%show-code-buttons` and `%drawing-definition` in
`lisp/library/ui-commands.lisp`).

We built the recording in phase 4 and left the menu entry for phase 5,
which then did not build it: for two phases every record paid for the walk
and nothing read what it found, and the speed work of chapters 114 and 120
went round it twice. The review after phase 5 asked us to build the entry
or stop recording (#243). Building it showed that the rule was wrong for
the code that draws most of all. A method counted only by its generic
function's name, so a viewer's `display-viewer` method counted as
`display-viewer`, which is Quokka's, and the walk went past it. In the
puzzle it found nothing at all: `draw-disk` presents each disk in tail
position, so its own frame is gone by the time the record is made (a tail
call reuses the caller's frame, chapters 10 and 86), and the next frame out was the
`display-viewer` method. Every disk would have answered "nothing drew
this". With the rule as it is now, a disk names the puzzle's
`display-viewer` method, which is the code a person would want to change.
The tail call still hides `draw-disk`, as it hides frames from SBCL's
backtraces; a program that wants its helper named can call it in any
position but the last.

The rule costs a little on every record, since the walk asks it of every
method on the stack. How a generic function's methods count is kept for
each name, as a function's answer is, and a method's specializers are
found by a small loop of its own rather than `last`, which parses an
optional count. A bare record now costs 98 steps more than before, 1,656,
and a viewer's redisplay costs one or two per cent less, because the walk
stops at the viewer's own `display-viewer` method instead of looking at
every frame to the bottom of the stack.

## Viewers that draw again

Some viewers are drawn once and added to: the listener's transcript grows
at the bottom, and its old entries change only when something says so.
Others draw themselves from a model every time. The Rolodex of the
tutorials draws its list of cards, and after a card is added it draws the
list again; nobody wants to write the code that works out which line to
insert where. `docs/design.md` decided that after every command, every
visible viewer of this second kind redraws, which is CLIM's
`:display-time :command-loop`.

Redrawing everything would make every record new, and a new record is a new
element in the page: an editor that is redrawn loses its caret, and every
redraw sends the whole viewer. So the fresh drawing is compared with the old
one, child by child, and a fresh record that can stand for an old one is
paired with it: one of the same class with the same `:key`, when the
program gave one; a presentation (chapter 112) of the same type showing
the same object; and otherwise the next old record of the same class, in
order. Only the differences between the two are sent. This is the
technique React made familiar in 2013 for its "virtual DOM", there over a
tree of page elements and here over output records, which is what the
design asked for when it said that redisplay compares records and not what
is on the screen.

Of each pair, the fresh record is kept and takes the old one's number,
along with everything the page knows by it: that it is shown, how much of
its text the page has, an editor's caret, the focus. This is the one way a
number passes from one record to another, and the page never sees the
change. When this chapter was written it went the other way round: the old
record stayed and was given the fresh one's properties, text and children.
That copied what the page shows and nothing else, so a slot of a record
class kept its value from the first drawing, and a program that had kept a
pointer to the record it drew held one that had been thrown away. Chapter
111 tells how that was found, and why we keep the fresh record.

A record that is matched but now stands in another place among its
siblings keeps its number, and the page is told to take it away and insert
it again, so its element in the page is made anew. As few records move as
must: those outside the longest run of records whose old places still
rise from left to right, which chapter 121 finds by patience sorting. When
the smallest disk of the Tower of Hanoi moves to the middle peg, one record
is taken away and inserted again and the disk's new place is sent;
nothing else of the picture is.
When this chapter was written, records were matched only by their place or
their key, so a record with no key that had shifted by one place matched
nothing, and in the puzzle everything after the disk that moved was taken
away and drawn anew.

The test is a counter viewer whose `display-viewer` writes `count 0`, and
below it, once the count reaches 2, a line in the accent ink. After the
first key the page is sent one change, `(:SET R8 :TEXT "count 1")` (R8,
since the tile, its frame, title and buttons come first); after the second,
the changed text and the new line, and nothing else.

## The command loop

The environment's top level is a loop in the main process. It waits for an
event, gives it to the viewer it is for, and then redraws and flushes. An
event arrives as text, an S-expression, and is read by a small reader of
its own, `%read-event-text`, which takes only keywords, integers, doubles,
strings, `t`, `nil` and lists of those. The text comes from outside, so
nothing in it is ever evaluated and no symbol but a keyword is made;
anything else in it makes it no event at all, and the loop skips it. A test
sends it `#.(error "no")`, an unfinished list, a number, an empty text and
a key for a record that does not exist, to make sure. When this chapter was
written, events were read by the world's own reader, under the standard
syntax and with `*read-eval*` off, which was as safe; chapter 114 replaced
it because it took 3.3 ms of the 28 a key cost natively.

```lisp
(defun %handle-event (event)
  ...
  (cond
    ((typep event '%frame-event) (%tick-viewers (event-seconds event)))
    ((typep event '%resend-event) (%send-surface nil) (flush-display))
    ((typep event '%split-event)
     (%resize-split (%event-split-tiles event) (%event-split-sizes event))
     (flush-display))
    ;; The history viewer lists the save points, and is drawn again.
    ((typep event '%host-event)
     (%run-command (lambda () (%host-event event)))
     (%after-event))
    (t (multiple-value-bind (used failed) (%run-command (lambda () (%dispatch-event event)))
         (if (or used failed (not (typep event '(or edit resize pointer-move key-up))))
             (%after-event)
             (flush-display))))))

(defun %run-command (thunk &optional viewer)
  (let ((%erring-viewer viewer))
    (restart-case
        (handler-bind ((serious-condition
                         (lambda (condition)
                           (unless %listener-evaluating
                             (%report-command-error condition)
                             (invoke-restart 'abort)))))
          (values (funcall thunk) nil))
      (abort ()
        :report "Return to the command loop."
        (values nil t)))))
```

Four kinds of event are not commands. A frame event, which the page sends
for every frame while a viewer that animates is on it (chapter 110), moves
those viewers on and draws them. `(:resend)`, which the page sends when
it could not read what it was sent, asks for the whole surface again. And
`(:split-sizes ...)`, which the page sends when the gap between two tiles
has been dragged, gives a split new weights (chapter 137). And
`(:save-points ...)`, which the page sends when the world starts and after
each change to its save points, gives the world the list to draw (chapter
138). It is one of the events in which the page tells the environment
something, which are all given to one generic function, `%host-event`
(chapter 140). The first two were there when this chapter was written; the
third came with #337 and the fourth with #328.

`%run-command` runs one piece of work as a *command*: an error that nothing
handles is given to the viewer it happened in, the work is abandoned through
the `abort` restart, and the loop goes on. The event is one command, and
`%after-event` draws each visible viewer as a command of its own, so a
viewer whose `display-viewer` signals stops no other from being drawn. The
exception is an error in a form the listener is running, which belongs to
the listener and its debugger (chapter 98).

What is done with the error is a generic function, `viewer-error`, so that
an application can decide. The default keeps the condition's text and draws
it in the error ink at the end of the viewer's next drawing, once; the
drawing after that does not have it, and reconciliation takes the line
away. A drawing that fails is replaced by the message alone, and a viewer
drawn every frame whose tick fails is told once and not ticked again until
an event draws it.

We did not build it this way first. The first command loop ran the event
and every redraw under one handler, and wrote the message at the end of
whichever viewer had the focus. The review after phase 5 (#232) put three
viewers side by side, Bad, Good and the listener, with Bad's
`display-viewer` signalling. Three presses of a key that counted up in
Good left Good at 0: the first error abandoned the whole redraw, and Good
came after Bad. The messages went to the listener, which had the focus, and
stayed under its input for good, seven lines after three keys; a ticking
viewer that failed added a line every frame. A typo in `display-viewer` is
the first mistake of anyone following a tutorial, so this was the first
thing such a person would have met.

A form the listener runs does not run in this loop. Each one runs in a
thread of its own, and when `read-line`, or the debugger's prompt, finds
nothing typed yet, the thread asks the command loop to show an editor for
the line and parks, taking no turns, until Enter in that editor wakes it
(chapters 104 and 110). The command loop goes on handling events
meanwhile, so editing and the other viewers go on working. And because the
only waiting the loop does is a host request, and a parked thread asks for
no turns, a world waiting for the person is idle (chapter 94).

When this chapter was written, a form ran in the command loop's own
process, inside the command that handled Enter, and the same loop ran
*inside* a form that wanted input: the stream it read from ran
`read-event-loop` until its line had been entered. Genera's listener read
this way, and so does every desktop toolkit's modal dialog, which runs an
event loop of its own until it is answered. We chose it because a thread
waiting for a line would have had to wait by yielding in a loop, which kept
the world from ever going idle. Its cost was that a form computing for ten
seconds froze every viewer for ten seconds. Chapter 104 made waiting park,
and chapter 110 then moved each form into its own thread. The nested loop
is still there for the one case left, a read made by the command loop
itself.

## What did it cost?

Two library files, `ui-records.lisp` and `ui-viewers.lisp`, and one
primitive. Writing them changed the protocol twice, as
described above: insertions by sibling, and a `(:focus id)` sent again when
a page is shown afresh, which the first version forgot, so that the caret
was nowhere when the environment started.
