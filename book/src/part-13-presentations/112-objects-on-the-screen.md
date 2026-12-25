# Objects on the screen

> *Where this fits.* Part XII gave the world a screen: output records that
> the world keeps and the page draws (chapter 96), viewers that draw
> themselves again after every event, and a listener. Chapter 110 let the
> screen keep turning while a form runs, and chapter 111 made the record on
> the page the one last drawn. This chapter makes what is on the screen
> point back at objects: a value you can inspect, a disk you can click, and
> commands that are buttons, keys and menu entries at once. With it, most of
> the Tower of Hanoi tutorial runs as it is written.

*Status: done, issues #205 to #208, step E of phase 5. The two things this
step left for the tutorial are built: the inks of a theme in chapter 113,
and dragging a value into an editor in chapter 121.*

## Output that remembers

When a terminal prints `(1 (2 3))`, the list is gone and only its characters
are left. To do anything more with it you copy the text and read it again,
which works for a list and fails for anything that does not print readably:
a hash table, a viewer, an object of your own class. The Lisp machines that
Symbolics built in the 1980s did it differently. Their output was made of
*presentations*: each printed object kept a reference to the object and to
the type it was shown as, so that pointing at it gave you the object itself.
CLIM, the Common Lisp Interface Manager, kept the idea, and so do we.

In Quokka a presentation is an output record like any other (chapter 96), a
container holding the text or shapes that show the object, with two slots
of its own, the object and its presentation type:

```lisp
(defclass presentation-record (container-record)
  ((object :initarg :object :reader presentation-object)
   (type :initarg :type :reader presentation-type)))
```

We considered two other places for the object. A table from records to
objects beside the tree would have been two things to keep in step, and a
property of the record could not hold it, since properties cross to the
page and an object cannot. Keeping it in the record is what chapter 111
made safe: redisplay keeps the freshly drawn record, so a disk on the page
holds the disk of the latest drawing.

A program makes one with CLIM's macro, which the tutorial uses for each
disk:

```lisp
(with-output-as-presentation (stream disk 'disk)
  (draw-rectangle* (- x half-width) (- bottom 12) (+ x half-width) bottom
                   :ink (nth (mod (1- disk) 6) *disk-inks*)
                   :corner-radius 3))
```

Inside a drawing the presentation becomes a group of the shapes its body
draws, an SVG `g` element, so the page finds it under the pointer at any
scale. Elsewhere it holds text, and `present` writes an object as `prin1`
would, inside one. The listener now presents every value it shows.

## Types without a type system

CLIM's presentation types are a type system of their own, with parameters
such as `(integer 0 10)`, and methods for presenting, parsing and comparing
each one. That machinery pays for itself in forms, where text typed into a
field must become a value of the right type, and forms are phase 6. For now
a presentation type is a name in a small lattice. Every Common Lisp type is
one, and two are compared with `subtypep`; `define-presentation-type` adds a
name under a supertype; and a name nobody defined, such as the tutorial's
`'disk`, is a type of its own directly under `t`. A command that wants an
integer accepts a click on a disk, because the disk's object is an integer,
and a command that wants a disk accepts nothing else.

## A command is a function

The tutorial's Back button is this:

```lisp
(define-command (step-back :applies-to hanoi-viewer
                           :label "Back" :keys (:arrow-left) :bar t
                           :when (plusp (current-step v)))
    (v)
  (decf (current-step v)))
```

It expands into a `defun` of `step-back` and a call that records a
description beside it: what the command applies to, its label, its keys,
whether it goes in the command bar, and a function made from the `:when`
form, with `v` bound to the viewer. The command is reached four ways, by its
button, by its key while the tile has the focus, by the menu a right press
opens, and by the command line, and all four read the same description.
CLIM collects commands into *command tables* that an application frame turns
into menus; we kept the collecting and moved the enabling onto the command
itself, so that a button can be drawn as not applying, and a key can do
nothing, without the application saying so twice.

Keys needed one more piece. A page cannot ask the world whether it wants a
key before the browser acts on it, so an editor already announced its keys
(chapter 97). A tile now does the same: it carries the keys of its viewer's
commands, and the page sends a key from that list while the tile has the
focus. The world gives the key to the viewer's `viewer-input` first, and to
the commands only if that declines it.

## The frame is drawn by Lisp

Phase 4's page drew each viewer's title bar itself. That was the easy way,
and it broke rule 1, since nobody could change from inside the world what a
tile looks like. The review after phase 4 (chapters 101 to 103) asked for
the frame to be drawn by Lisp (#150), and the command bar, which lives in the frame, made it urgent.
Each viewer is now shown in a *tile*, a record holding a frame and then the
viewer's own record, and the frame is drawn by a generic function,
`display-viewer-frame`, whose default draws the title and a button for each
bar command. Changing how tiles look is a method.

The first measurement was poor. Every event redrew every frame, half a dozen
new records for each tile, and making a record cost about 0.7 ms natively,
so a key at the Hanoi viewer took 290 ms in the browser. We borrowed another
of CLIM's ideas, the *cache value* of `updating-output`: a frame is drawn
again only when `viewer-frame-cache-value`, its title and each bar
command's label and whether it applies, has changed. Two more changes
followed from the same measurement. Records lost their `:after` method on
`initialize-instance`, so that `make-instance` takes its fast path for them
(chapter 101's *plain* classes), and reconciliation compares a record's
properties as they are before turning them into what the page reads, which
was half of its cost. That brought a key to about 200 ms in the browser,
against a target of 4 ms, and the rest was the cost of an accessor and of
`make-instance` in general, which the speed work of phase 5 (#169) was
for. Chapters 114 and 120 took a key to about 14 ms, still above the
target; chapter 121 ends with today's figures beside their targets.

## Opening a viewer

`define-viewer` is a thin macro, as `docs/design.md` decided. Its expansion
is the class and one method per option, which the listener shows:

```
HANOI> (macroexpand-1 '(define-viewer hanoi-viewer () ((disks :initform 4)) (:minimum-size 320 220)))
(PROGN (DEFCLASS HANOI-VIEWER (VIEWER) ((DISKS :INITFORM 4))) (DEFMETHOD VIEWER-MINIMUM-SIZE ((V HANOI-VIEWER)) (VALUES 320 220)) (QUOTE HANOI-VIEWER))
```

The tutorial prints it on two lines; Quokka has no pretty printer yet.

The quoted name at the end is the value of the whole form, so
`define-viewer` answers `HANOI-VIEWER`, as `defclass` answers its class and
`defun` the function's name. At first the expansion ended with the last
option's method, and the listener answered a definition with
`#<STANDARD-METHOD VIEWER-MINIMUM-SIZE (HANOI-VIEWER)>`, which told a
beginner nothing about what they had made; the review after phase 5 noticed
it (#243).

`open-viewer` makes the viewer where it is called, usually the listener's
thread, and asks the command loop to place it (chapter 110's rule: only the
command loop touches the screen). The tile with the focus is split along its
longer side, which the world knows because the page reports each tile's
size, and the new viewer takes the focus. One trap was waiting here. The
viewer used to compute its title when it was made, and Hanoi's title reads a
slot that its own `:after` method fills, which runs after the base class's,
so the title now waits until the frame is drawn. The window's own
operations, *Zoom*, *Split* and *Close*, are commands like any other, with
`:bar t`; so they are buttons in every frame, and keys and menu entries too.

## The command line

The last of the four ways is Genera's command processor, made small. Under
the tiles sits a one-line editor, the command line, and a command typed
there by its name, `Step Forward`, runs on the tile that last had the
focus. Case does not matter, nor how many spaces there are between the
words. The line looks for the name in three ways, and the first that finds
anything decides: the command's title or its function's name
(`step-forward`, or `hanoi::step-forward` with its package); its label,
*Forward*; the start of its title, `step f`. When what was typed could mean
several commands, the line names them:

```
Step could be: Step Back, Step Forward.
```

Where two commands share a title, as two programs' `step-back`s would,
the line adds each function's name with its package, which can then be
typed. At first the line said "There is no command named Step." for a name
that could mean several, and the review after phase 5 found the case that
hurt: once a program labelled a command of its own *Inspect*, the label
meant two commands, its start matched *Inspector Back* too, and the
system's *Inspect* could no longer be reached by its label at all.

A command that does not apply says why. Usually the only reason the world
has is the `:when` form, so it shows that:

```
Step Back does not apply now: (PLUSP (CURRENT-STEP V)) is false.
```

A `:when` that signals says no, and says what it signalled, on the command
line and when the pointer rests on its button:

```
Bad When does not apply now: (FOO V) could not be asked: The function HANOI::FOO is undefined.
```

Until the same review it was caught and
dropped, so a beginner whose `:when` called a misspelt function saw a
button that never applied and no reason why.

A command on a presentation type, such as *Inspect*, needs an object, and
the command line asks for one: the next click on a presentation of the
right type supplies it. Genera and CLIM do this with `accept`, which waits
inside the command until the object arrives. In a browser nothing may wait
(rule 4), so the command line keeps the command as pending instead, and the
click that comes later finishes it. A command with more than one argument
would need a form to fill in, which belongs with the fields of phase 6.

## The inspector

A right press on a presentation opens a menu of the commands that apply to
its type. One of them applies to everything: *Inspect*, which shows the
object in the inspector, a viewer that lists the object's parts as
presentations of their own, so that a click on a part goes inside it and
*Back* comes out again. What the parts of an object are is the generic
function `inspector-fields`, with methods for instances, structures, lists,
vectors, hash tables and symbols; a program adds one for its own objects.
`cl:inspect` opens the same viewer in the environment, and at a terminal
prints the parts, as SBCL's does.

## A press and its release

A menu closes when you press anywhere outside it, and the release of the
press that opened it leaves it open, as in every desktop toolkit. For a
while it did not: from phase 5, when this chapter's menus were built, until
4 Dec 2026, a right press opened the menu and its release closed it again, before the page had drawn it, so a person saw no
menu at all, and the page had already cancelled the browser's own. The
world closed an open menu on any press or release outside it, and the
release of a right press happens over the presentation, which is outside
the menu. The menu key, which sends a press alone (chapter 122), always
worked.

The tests did not see it, because every one of them sent the world a right
press as one event, `(:pointer ... :action :down ... :button 2)`, and a
mouse sends two. We found it by using the environment rather than by
testing it (#319). A release now dismisses nothing, and
`a_right_press_opens_a_menu` in `crates/quokka-wasm` sends the press and
its release together, as the page does.

## What did it cost?

No Rust. Three library files, `ui-presentations.lisp`, `ui-commands.lisp`
and `inspector.lisp`, and the tiles in `ui-viewers.lisp`; in the page, tiles,
buttons, menus and presentations, and one more version of the display
protocol, since a viewer's node changed shape. The tests type the
tutorial's code into the listener, at first from a copy and since chapter 142
from the tutorial's text; a Node test steps the puzzle to move 8 and compares
the screen as text. At the end of this step the tutorial still needed the
inks of a theme (`shade`, which chapter 113 built in step F), dragging a value
into an editor (chapter 121), and the systems and the browser of phase 7
(chapters 132 and 136).
