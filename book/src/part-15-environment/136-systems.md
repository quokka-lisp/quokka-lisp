# Systems

> *Where this fits.* The browser (chapter 132) lists every package in the
> world in one column, and desktops (chapter 134) give each task a screen
> of its own. Neither knows what a *program* is: which packages belong
> together, and what should appear when you start it. This chapter adds
> systems, a program's packages under its name, with the viewer and the
> layout it starts with. Making one needs a name, so the command line
> learns to take typed arguments as well as clicked ones, and the browser
> gets the column in front of its packages that it was drawn with from the
> start.

*Status: done, step D of phase 7 (#327).*

## A program by its name

The Rolodex of chapter 129 is one package, `rolodex`. A larger program is
several: the game of the Quokka Hop tutorial keeps its sounds in
`hop.sound` and the game in `hop`, and a program that imports vCards would
add `rolodex.import`. To the world these are packages like any others,
listed in the browser beside `COMMON-LISP-USER` and whatever you made last
week, and nothing says that three of them are one program.

Starting the Rolodex had the same problem from the other side. Chapter 126
opened it with two forms, `(open-layout 'rolodex-layout)` and
`(open-viewer 'card-list :slot :main)`, which you had to remember, and
which put the Rolodex beside whatever tile had the focus.

A **system** is the answer to both: a program's packages, under a name,
with the viewer it starts with and the layout of the desktop it starts on.

```lisp
(define-system :rolodex
  (:packages :rolodex)
  (:main-view rolodex:card-list)
  (:layout rolodex:rolodex-layout))
```

Common Lisp programmers know the word from ASDF, *Another System
Definition Facility*, whose `defsystem` describes a program kept in files:
which files, in which order to compile and load them, and which other
systems must be loaded first. The Lisp machines had a `defsystem` before
it, which did the same for Genera's files. Ours is smaller, because a
program in Quokka is not kept in files. It lives in the world, as
definitions, so there is nothing to load and no order to load it in; what
is left to say is which packages belong together, and how the program
starts. A system names packages where ASDF's names files.

## Defining one

`define-system` takes a name and clauses, each a list that begins with a
keyword: `:packages` with any number of package names, and `:main-view`,
`:layout` and `:documentation` with one value each. A clause it does not
know is an error that lists the four, since a misspelt `:main-veiw` would
otherwise be a system that silently starts nothing. The clauses are data,
not evaluated, as `defpackage`'s are, and the macro passes them on
quoted:

```lisp
(defmacro define-system (name &body clauses)
  `(%define-system ',name ',clauses))
```

A system's name is a string in lower case. `:rolodex`, `rolodex` and
`"Rolodex"` all name the system `rolodex`, which is what ASDF's
`coerce-name` does with a symbol. ASDF keeps a string as it was written;
we lower it too, so that the name typed on the command line and the name
written in a definition can never differ only by case.

Defined again, a system takes every option from the new definition, and a
clause that is left out is gone, as a slot left out of a second `defclass`
is. The system object stays the same one, though, so a desktop that
remembers it (below) still finds it. Packages are kept by name, not as
package objects. A system can name a package before it exists, which
*New System* relies on, and a package deleted and made again is still in
its system. `system-packages` answers the ones that exist.

## A package is in one system

The browser lists a system's packages under it, and *Start Application*
opens one desktop per system. Both would have to choose if a package
could be in two, so a package is in at most one. Naming a package that
another system has is an error, and like `defpackage`'s errors in SBCL it
offers a way on:

```lisp
          (cerror "Move the package ~A from the system ~A to ~A."
                  "The package ~A is in the system ~A already, and a package is in one system; it cannot also be in ~A."
                  package (system-name other) name)
```

`cerror` signals an error with a `continue` restart, whose report is the
first string. In the listener's debugger (chapter 89) that is the first
choice, *Move the package ROLODEX from the system cards to rolodex*, and
choosing it moves the package. The other system's own `define-system`
still names it, and moves it back if it is run again. We considered
moving it silently, which is what a later definition does to almost
everything else in Lisp, and refused: a package changing programs is
rarely what anyone meant.

## A definition like any other

The world records every defining form it evaluates (chapter 84), so that
the browser can list it and the definition editor open it. A system is
one more kind of definition, `:system`, named by its name. Teaching the
world that was one line in the table of defining operators and three in
the function that works out what a form defines:

```lisp
            (:system (values kind (if (or (stringp name) (symbolp name))
                                      (string-downcase (string name))
                                      name)))
```

A system is listed in the package its text was read in, under the heading
*systems*. That is usually the program's own package, since *New System*
defines it there, and the package's text (chapter 133) includes it, so a
program's whole text holds its system as well.

## Typing an argument

*New System* needs a name, and until this step the command line could not
ask for one. A command that took more than the viewer it ran on asked for
the rest to be clicked (chapter 125): *Edit Card: click a card*. A name
that does not exist yet cannot be clicked.

CLIM's `accept`, which the command line was modelled on, takes an object
of a presentation type either way: clicked, if one is on the screen, or
typed, read by the type's parser. Quokka has had the parser since fields
(chapter 124): `parse-input` turns text into an object of a type, by the
type's own method or, for a string type, by taking the text as it is. So
the command line now takes a typed argument when it knows how to turn text
into one:

```lisp
(defun %accepts-typed-p (type)
  (and type
       (not (eq type t))
       (or (presentation-subtypep type 'string)
           (%find-presentation-method 'parse-input type))
       t))
```

Any other type is still only clicked. Reading arbitrary text with the Lisp
reader would make the command line a second listener, with every one of a
listener's problems and none of its editor.

There are two ways to type an argument. The first is after the command's
name: *New System shop*. The line first looks for a command named by the
whole text, as it always did, and only if none is found does it look for
one whose whole title, label or function name begins the text, followed
by more. The longest name wins, so that a command called *New System
Draft* would be found whole, with nothing typed after it. The second is
on a line of its own, while a command waits: type *New System*, and the
line says *New System: type a new system name*; the next line typed is the
name. A command that waits for an argument of a type that can be typed
takes the next line, and Escape forgets it.

Text that is not one of the type's objects is told on the line, and the
command keeps waiting for another try. Here a name with a space in it
cannot name a package:

```
"my shop" cannot name a system: a name is letters and digits, and - . or _ after the first. New System: type a new system name.
```

The check is the `parse-input` method of a presentation type of *New
System*'s own, `new-system-name`. The first version took a plain
`'string` and checked the name in the command's body, where a bad name was
an error in the command, which opened the debugger on the tile the command
ran on; a typing mistake deserved a sentence on the line instead.

What the line asks for is said in three ways: *click a card* for a type
that can only be clicked, *type a name* for a plain string, named by its
parameter since "type a string" says nothing, and *type or click a system*
for a type that can be both. The help viewer (chapter 135) uses the same
words in its *Then type a name.*

One mistake surfaced in the browser, not in a test. *Start Application
cafe* answered *There is no command named Start Application cafe*. A
command on a presentation type writes its first parameter without a type,
`(s)`, because its type is what the command applies to, and the line had
taken the parameter's own type, `t`, which cannot be typed. One function
now answers a command's argument at a place, with the first one's type
taken from `:applies-to`:

```lisp
(defun %command-argument (command index)
  (let ((argument (nth index (command-arguments command))))
    (if (and (eql index 0) argument (not (%viewer-command-p command)))
        (list (first argument) (or (command-applies-to command) t))
        argument)))
```

Before it, the line had also asked for such a command's object as
*anything shown*, and accepted a click on anything.

A button can ask too. `command-button` given fewer arguments than its
command takes makes a button that starts the command on the command line,
as typing its name there does, and gives the line the focus. That is how
the browser has a *New System* button although the command needs a name.

## New System

*New System shop* runs one entry in the listener, the three forms you
would have typed:

```lisp
(defpackage :shop
  (:use :common-lisp))

(in-package :shop)

(quokka-ui:define-system :shop
  (:packages :shop))
```

and when they are done it opens the package's definition in the
definition editor (chapter 131), where you say what the package uses and
exports. We made it a listener entry, and not a function that makes a
package and a system directly, for three reasons. The listener journals
every entry it runs (chapter 117), so a reload makes the system again.
The entry shows, as text, exactly what was done, which a person could
have typed and can read. And the `in-package` moves the listener into the
new package, so that the next form you type is read there.

That last part needed a change. The definition editor and a package's
text also run their text as a listener entry (chapters 131 and 133), but
*pinned* to a package: read in the package of the definition, leaving the
listener where it was. An entry run with no package is now read in the
listener's package, as if typed, and an `in-package` in it moves the
listener. Our first run moved the listener and left its prompt saying
`CL-USER>`, because the entry ran above the form waiting at the bottom,
whose prompt had been drawn before. The listener now draws that prompt
again when an entry run above it leaves another package.

The new package uses `COMMON-LISP` alone, and the `define-system` is
written `quokka-ui:define-system`, since that package does not use
`QUOKKA-UI`. A package made for an application will want it, and the
definition editor that opens is where you add it.

## Start Application

*Start Application rolodex*, or a click on a system after *Start
Application*, or `(start-application :rolodex)` at the listener: one
`define-command` makes the command and the function, since the command's
function is an ordinary function of the system. It gives the program a
desktop of its own, named after the system:

```lisp
(defun %start-application (system)
  (let ((open (find system (desktops) :key #'%desktop-system)))
    (if open
        (show-desktop open)
        (let* ((layout (system-layout system))
               (spec (if layout
                         (or (gethash layout %layouts)
                             (error "There is no layout named ~S, which the system ~A names."
                                    layout (system-name system)))
                         '(:slot :main)))
               (desktop (make-instance 'desktop :name (system-name system))))
          (setf (%desktop-system desktop) system)
          (%place-desktop desktop spec)
          (open-viewer (system-main-view system)
                       :slot (if (%slot-entry :main) :main (car (car %surface-slots))))
          desktop))))
```

A desktop remembers the system it was opened for, so a second *Start
Application* shows the desktop the program already has, as clicking an
open application's icon does on a phone. The main view goes into the
layout's `:main` slot, or its first slot if it has none; with no layout,
it is all there is on the desktop. *Close Desktop* (chapter 134) closes
an application's desktop like any other, and the next *Start Application*
opens a new one. A system with no main view has nothing to start, and the
command says so instead of running: *Start Application does not apply
now: the system has no main view.*

## The browser's first column

The browser was drawn with a column of systems in front of its packages
before either existed, and chapter 132 built the two columns after it. The
first column now lists your systems, in the order you defined them, and
then two more entries: *other packages*, the packages of yours that are in
no system, and *the system*, Quokka's own. Choosing one lists its packages
in the second column, and choosing a package its definitions in the
third. `(browse :rolodex-package)`, or the listener's *Browser* button,
chooses the package and whatever holds it.

The browser draws its columns only when what they show may have changed,
keeping them in one `updating-output` (chapter 130) whose cache value is
the world as the browser sees it. Systems are a fourth part of that world,
compared by `eq`: a fresh cons in `%systems-epoch` whenever a system is
defined. A counter would do the same in a running world, but nothing the
warm rebuild runs may depend on a counter that differs between two
rebuilds (chapter 41), and two fresh conses are never `eq` however many
were made before.

The *New System* button under the columns was dearer than anything else
in the step. The step benchmark (chapter 101) redraws a browser in which
nothing changed, as happens after every event while it is on the screen,
and that went from 12,718 steps to 50,733. Our first guess was the
`fresh-line` that put the button on a line of its own, which asks the
stream which column it is at; taking it out saved nothing. The step
profiler then showed `terpri` into the button's block costing more than
the button itself; replacing it with a record saved 3,000. The rest was
what any record drawn afresh after every event costs: it has to be
matched with the one drawn before and compared with it, property by
property, so that the page is told only what differs. The columns cost
nothing on a redraw because `updating-output` puts their old record back
itself, which needs no comparing. So the button got an `updating-output`
of its own, cached on whether the listener is free, since the command
does not apply while it runs a form, and on the table of commands. An
unchanged browser now costs 17,267 steps.

## What did it cost?

No Rust and nothing in the page. `systems.lisp` is new; the command line
takes typed arguments; the browser has a column more; an entry run in the
listener may leave another package.

The step benchmark moved in three places. Every frame looks through the
commands of its viewer for the ones in its bar, and *New System* applies
to every viewer, so drawing a frame costs 36 steps more, as *Help* did. A
row's button costs 10 steps more, for the new choice in `command-button`.
And an unchanged browser costs 4,500 more, for the button's cache. We
also took out a `present` method for systems, which would have shown a
system at the listener as `rolodex` rather than `#<SYSTEM rolodex>`:
`present` looks along a type's supertypes through every type that has a
method, and one more method made each row of the benchmark's list of a
hundred numbers 230 steps dearer. A system prints as a desktop does.

The warm rebuild compiles 45 forms more, `(:FORMS 3619 :REPLACED 2558)`.
The three tutorials say that systems are built, and their tests still
type the `defpackage` into the listener, which is what *New System* and
the edit after it do.

## What is still missing?

A system cannot be removed, and its packages cannot be moved between
systems from the browser, only by editing the definitions. Its
documentation is kept and shown nowhere yet. A system says nothing about
what it needs from other systems, which ASDF's `:depends-on` says, because
nothing here is loaded; when export (step G) gives a program to someone
else, what it needs will matter.

Only strings and types with their own `parse-input` can be typed, and a
typed argument is not completed as a name in the listener is (chapter
119). Renaming a desktop could now be a command that takes its new name,
and is still `(setf desktop-name)` at the listener.
