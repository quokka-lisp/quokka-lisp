# Tutorial: the Tower of Hanoi

> *Phase 5's gate* (#210), *and, in full, phase 7's* (#332). This tutorial
> was written before the environment existed, to find out what writing a
> small graphical program should feel like, and it is now a test:
> `scripts/smoke-wasm.mjs` follows it from this file, giving every command,
> typing every block of code and comparing every answer with the one printed
> here, and checks each screen it describes. All of it is built, except what
> *Try next* says is not.

In this tutorial you will write a program that solves the Tower of Hanoi and
shows the solution in a tile of its own, one move at a time, with a *Back*
and a *Forward* button. It takes about forty minutes. You will meet systems
and packages, a recursive solution, a viewer of your own, Quokka's drawing
functions, commands that become buttons, and changing a program while it is
on the screen.

The puzzle, if you have not met it: three pegs, and a stack of disks on the
first, each smaller than the one below. Move the whole stack to the third
peg, one disk at a time, never putting a disk on a smaller one.

## 1. A system and an empty package

Everything you write in Quokka lives in a package, and a program of more
than a few lines gets a system of its own to hold its packages. In the
browser, press *New System* under the columns, or type
the command in the command line at the bottom of the screen:

```
New System hanoi
```

Quokka makes a system called `hanoi` with one empty package, also called
`hanoi`. It does so in the listener, as three forms you could have typed, a
`defpackage`, an `in-package` and a `define-system`, so the listener's
prompt changes to `HANOI> `; then it opens the package's own definition in
an editor. Change it to say what the package uses and what it offers to
others:

```lisp
(defpackage :hanoi
  (:use :common-lisp :quokka-ui)
  (:export #:hanoi-viewer #:solve))
```

Press Cmd-Enter (Ctrl-Enter where there is no Cmd key). The definition is
installed, and you are ready to write the first function.

You can also follow this tutorial without the editors, by typing each form
into the listener. The second form is then this one, which *New System* ran
for you:

```lisp
(in-package :hanoi)
```

## 2. Solving it in the listener

The solution is three sentences long, and the third is where the recursion
is. To move *n* disks from one peg to another: move the *n − 1* disks above
the largest out of the way, onto the spare peg; move the largest disk; then
move the *n − 1* disks from the spare peg onto it. Moving *n − 1* disks is
the same problem, smaller, and moving none is nothing at all.

Press *Browser* in the listener's bar. The browser opens with the package
`hanoi` selected; press *Add Definition* in its bar, and in the empty editor
that opens write:

```lisp
(defun solve (n &optional (from 0) (to 2) (via 1))
  "The moves that take N disks from peg FROM to peg TO, as (FROM . TO) pairs."
  (if (zerop n)
      '()
      (append (solve (1- n) from via to)
              (list (cons from to))
              (solve (1- n) via to from))))
```

Cmd-Enter installs it. Try it in the listener:

```
HANOI> (solve 3)
((0 . 2) (0 . 1) (2 . 1) (0 . 2) (1 . 0) (1 . 2) (0 . 2))
```

Seven moves, and the fourth, `(0 . 2)`, is the largest disk going home with
the other two parked on the middle peg. `(length (solve 10))` is 1023:
every disk you add doubles the work and adds one.

The result is a presentation: what you see on the screen remembers the list
it stands for. Right-click it and choose *Inspect* to see the list as a
table. Or type `(length )` at the prompt and drag the result in before the
closing parenthesis: Quokka writes the list there with a quote in front,
`(length '((0 . 2) (0 . 1) ...))`, so that it is read as a list and not as a
call, and the answer is 7.

## 3. From moves to positions

To show the puzzle we need positions, not moves: where every disk is after
each move. A position is three lists, one per peg, the top disk first.
Disks are numbered from 1, the smallest, to *n*. Write these three
functions as you wrote `solve`, in an editor, or type them into the
listener, whichever you like; a definition is the same either way, and the
browser lists it.

```lisp
(defun start-position (n)
  "All N disks on the first peg."
  (vector (loop for disk from 1 to n collect disk) '() '()))

(defun apply-move (pegs move)
  "The position after MOVE, a (FROM . TO) pair. PEGS is not changed."
  (let ((pegs (copy-seq pegs))
        (disk (first (aref pegs (car move)))))
    (setf (aref pegs (car move)) (rest (aref pegs (car move))))
    (push disk (aref pegs (cdr move)))
    pegs))

(defun positions (n)
  "Every position from the start to the end, one more than there are moves."
  (let ((pegs (start-position n)))
    (cons pegs
          (loop for move in (solve n)
                collect (setf pegs (apply-move pegs move))))))
```

`apply-move` copies the vector and never changes a list, so every position
in the result is its own and stepping back is just looking at an earlier
one. Check the last position:

```
HANOI> (car (last (positions 3)))
#(NIL NIL (1 2 3))
```

## 4. A viewer of your own

A tile on the screen shows a **viewer**. The window manager knows only a few
things about one: its title, how small it can usefully be, and how to ask it
to draw itself. Everything else is yours. `define-viewer` defines a class of
viewer, with slots like any `defclass`:

```lisp
(define-viewer hanoi-viewer ()
  ((disks :initarg :disks :initform 4 :reader disks)
   (step :initform 0 :accessor current-step)
   (all-positions :reader all-positions))
  (:minimum-size 320 220))

(defmethod initialize-instance :after ((v hanoi-viewer) &key)
  (setf (slot-value v 'all-positions)
        (coerce (positions (disks v)) 'vector)))

(defmethod viewer-title ((v hanoi-viewer))
  (format nil "Tower of Hanoi · move ~D of ~D"
          (current-step v) (1- (length (all-positions v)))))
```

`:minimum-size` matters because tiles share the screen. When the window
manager splits a tile beside this one, it will not make this one smaller
than 320 by 220, so the pegs never get squashed.

`define-viewer` is a small convenience and nothing more. Ask the listener
what it means:

```
HANOI> (macroexpand-1 '(define-viewer hanoi-viewer () ((disks :initform 4)) (:minimum-size 320 220)))
(PROGN (DEFCLASS HANOI-VIEWER (VIEWER) ((DISKS :INITFORM 4))) (DEFMETHOD VIEWER-MINIMUM-SIZE ((V HANOI-VIEWER)) (VALUES 320 220)) (QUOTE HANOI-VIEWER))
T
```

Quokka prints it on one line, since it has no pretty printer yet to break
it where the parts begin. The `T` under it is a second value, by which
`macroexpand-1` says that there was a macro to expand.

A viewer is a class whose superclass is `viewer`, and each option is a
method on one of the functions the window manager calls. Anything you can
say with an option you could also say with a `defmethod` of your own.
The quoted name at the end is the form's value: `define-viewer` answers the
viewer's name, as `defun` answers the function's.

## 5. Drawing

A viewer draws itself in `display-viewer`, a generic function you write a
method for. A viewer's own coordinates are logical pixels, one to a CSS
pixel whatever the screen, so that text and controls keep their size when a
tile grows. A picture wants the opposite, and `with-drawing` gives it a box
of its own: here 300 wide and 180 high, with the origin at the top left and
*y* growing downwards. `:scale :fit` fits that box to the tile and keeps its
proportions, which is why zooming the tile later needs no code. Clicks are
mapped back through the same scaling, so a disk is found where you click it
at any size.

```lisp
(defparameter *disk-inks*
  (list +coral+ +amber+ +teal+ +blue+ +purple+ +pink+))

(defun peg-x (peg) (+ 55 (* peg 95)))

(defun draw-disk (stream disk n x level)
  (let ((half-width (+ 10 (* 34 (/ disk n))))
        (bottom (- 160 (* level 14))))
    (with-output-as-presentation (stream disk 'disk)
      (draw-rectangle* (- x half-width) (- bottom 12) (+ x half-width) bottom
                       :ink (nth (mod (1- disk) 6) *disk-inks*)
                       :corner-radius 3))))

(defmethod display-viewer ((v hanoi-viewer) stream)
  (let ((pegs (aref (all-positions v) (current-step v)))
        (n (disks v)))
    (with-drawing (stream :width 300 :height 180 :scale :fit)
      (draw-rectangle* 10 160 290 166 :ink +structure+)
      (dotimes (peg 3)
        (let ((x (peg-x peg)))
          (draw-rectangle* (- x 2) 50 (+ x 2) 160 :ink +structure+)
          (loop for disk in (reverse (aref pegs peg))
                for level from 0
                do (draw-disk stream disk n x level)))))))
```

Four things to notice.

1. The drawing functions end in a star, `draw-rectangle*`, because they take
   coordinates as separate numbers. The convention is CLIM's, which
   Quokka's drawing follows; in CLIM the versions without a star take point
   objects, and Quokka does not have those.
2. `(/ disk n)` is a ratio, 1/4 for the smallest of four disks. Drawing
   takes any real number, so you never have to round.
3. Inks such as `+coral+` and `+structure+` are named colours from the theme,
   not fixed values. In the dark theme they come out darker, and you did
   nothing for it.
4. `with-output-as-presentation` makes each disk a presentation of its
   number. Once the tile is open, in section 7, right-click the third disk
   and *Inspect* shows `3`, a fixnum, which is Lisp's name for a small
   integer. Any command that wants a disk will accept a click on one.

## 6. Commands, buttons and keys

`display-viewer` draws only the puzzle. The Back and Forward buttons are
commands, and a command is an ordinary function with a little more said
about it:

```lisp
(defun last-step (v) (1- (length (all-positions v))))

(define-command (step-back :applies-to hanoi-viewer
                                  :label "Back" :keys (:arrow-left) :bar t
                                  :when (plusp (current-step v)))
    (v)
  (decf (current-step v)))

(define-command (step-forward :applies-to hanoi-viewer
                                     :label "Forward" :keys (:arrow-right) :bar t
                                     :when (< (current-step v) (last-step v)))
    (v)
  (incf (current-step v)))
```

The buttons appear in the bar in the order the commands are defined, which
is why Back comes first.

`:bar t` puts the command in the tile's command bar, which the window
manager draws in the tile's frame, so every program's buttons sit in the
same place. `:when` says when the command makes sense: at the last move
Forward is shown as not applying, the right arrow does nothing, and typing
`Step Forward` says why. The same command can be run four ways: its button,
its key while the tile has the focus, the command line, and the menu you get
by right-clicking the tile. A button that belongs inside the drawing itself
is placed with `command-button`; Hanoi has none.

After any command, Quokka redraws every visible viewer. It does not draw
everything again: it compares the new drawing with the last one, record by
record, and changes only what differs, which after one move is one disk.
This is *incremental redisplay*, and it is why you can write
`display-viewer` as if it drew from scratch every time. The disk jumps to
its new place; making it travel there is in *Try next*.

## 7. Opening the tile

In the listener:

```
HANOI> (open-viewer 'hanoi-viewer :disks 4)
#<HANOI-VIEWER Tower of Hanoi · move 0 of 15>
```

A new tile appears. Quokka has split the tile that had the focus, the
listener, along its longer side, and put the Hanoi viewer in the new half.

![The Hanoi viewer beside the listener, at move 0](../../book/src/mockups/png/11-tower-of-hanoi-1.png)

*The new tile beside the listener. Back does not apply yet, so it is drawn dashed.*
Press the right arrow fifteen times, or click *Forward*, and watch the disks
go across. Click *Back* to see a move again.

![The Hanoi viewer at move 8 of 15](../../book/src/mockups/png/11-tower-of-hanoi-2.png)

*Move 8: the largest disk is home, and the other three wait on the middle peg.*

Back and Forward are in the tile's command bar, next to the standard
decorations every tile gets: *Zoom*, *Split* and *Close*. Click *Zoom* and the tile fills the screen, the drawing scaled
up because of `:scale :fit`; click it again and the tile returns to exactly
where it was. You wrote no code for either.

![The Hanoi viewer zoomed to fill the screen, at the last move](../../book/src/mockups/png/11-tower-of-hanoi-3.png)

*Zoomed, at the last move. Forward no longer applies.*

## 8. Changing it while it is on the screen

Every disk a different colour is cheerful but tells you nothing. Shade the
disks by size instead. Select `draw-disk` in the browser and press *Edit*,
change the line that gives its ink so that it depends on the disk's size,
and press Cmd-Enter.

```lisp
:ink (shade +teal+ (/ disk n))
```

The tile redraws at once, at the same step, with the same disks in the same
places. After every definition you install, as after every command, Quokka
redraws the visible viewers, and this time `display-viewer` calls the new
`draw-disk`. Nothing was restarted, and the viewer object, with its step, is
the one you had.

![The new draw-disk in the editor, and the viewer redrawn with shaded disks](../../book/src/mockups/png/11-tower-of-hanoi-4.png)

*The changed draw-disk, and the tile redrawn at the step it was on.*

## 9. Keeping it

The browser marks with an asterisk what has changed since your last commit,
which so far is everything. When you like the program, open the history
viewer, which lists what changed, by typing on the command line:

```
History
```

and commit the program with a message:

```
Commit Tower of Hanoi, first version
```

The asterisks go. If a later change goes wrong, right-click the commit in
the history viewer and choose *Roll Back*: Quokka says what it will put back,
and when you agree the definitions are as they were.

To give the program a desktop of its own,
name its main view in the system's definition, which the browser lists
under the package's *systems*:

```lisp
(define-system :hanoi
  (:packages :hanoi)
  (:main-view hanoi-viewer))
```

The next command then opens the puzzle on a desktop named `hanoi`:

```
Start Application hanoi
```

To give the program to someone who does not use Quokka, export it as a web
page:

```
Export As Web Page hanoi
```

You get one file, `hanoi.html`, that opens straight into the puzzle, with
the Back and Forward buttons, and nothing else of the environment.

## Try next

- Make the disk travel: up its peg, across, and down the other. Declare the
  viewer `(:display-time :every-frame)`, so that `display-viewer` runs on every
  frame the host announces, and keep the journey in a slot of its own, say
  `flight`, with the disk, the two pegs and how far it has got. Forward
  still sets the step at once and starts a flight; `display-viewer` draws
  the moving disk where the flight says, and the flight ends when it
  arrives. The step and the flight are kept apart on purpose: while disk 1
  is in the air the step is already 8, so Back, the inspector and saving
  the world all see a true position, never a half-made move.
- A *Play* command that steps forward by itself, twice a second. It needs a
  process of its own, made with `quokka-thread:make-thread`, so that the
  listener still answers while it plays; the process takes a step, calls
  `(redisplay v)`, and waits with `(sleep 1/2)`.
- A field for the number of disks, above the picture: `text-field`, which the
  Rolodex tutorial explains, with `:type 'integer`. Fifteen disks is 32,767
  moves; a step counter that is a presentation can take you to any of them.
- *Not built yet; sound belongs to phase 8.* A sound on every move, pitched
  by the disk's size: `(play (pluck (disk-pitch disk)))`, with `pluck` built
  from an oscillator and an envelope.
