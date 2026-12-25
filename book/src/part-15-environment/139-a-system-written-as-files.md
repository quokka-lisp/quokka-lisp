# A system written as files

> *Where this fits.* Chapter 133 made a package's text, chapter 136 gave a
> program's packages one name, and chapter 138 kept its states inside the
> world. The program has never left that world. This chapter writes a
> system out as files that any copy of Quokka can load, with the values of
> the variables you choose, and makes sure that private data is not among
> them. The next step of the work, a program exported as a web page, will
> load the same files into a world of its own.

*Status: done, the first half of step F of phase 7 (#329), with #341. The
web page is the second half and is not built yet.*

## Giving a program away

Say you have written a game in which a quokka crosses a road. It has two
packages, `hop` for the game and `hop.sound` for its noises, and they are
the system `hop`. A friend has Quokka too and wants to change the game. Until
now you could give them your whole world, 7 MB with your scratch work and
your address book in it, or copy each package's text by hand and tell them
which to load first.

*Export System hop*, on the command line or on the system in the browser,
writes the system as files, and the browser saves them as one archive,
`hop.zip`:

```
hop/system.lisp
hop/hop.sound.lisp
hop/hop.lisp
hop/values.lisp
```

Each package is one file, and what is in it is the package's text as
chapter 133 makes it, comments included. `system.lisp` loads the others.
Your friend types `(load "hop/system.lisp")` and has the game.

A file has to be loaded after what it needs. `hop` uses `hop.sound`, so its
`defpackage` fails unless `hop.sound` exists already. The system lists its
packages in the order you wrote them, which need not be that order, so the
export works it out: each package goes after those of the system it needs.
Putting things in an order in which each comes after what it depends on is
called a **topological sort**, and `make` and every package manager have one.

```lisp
(defun %packages-in-load-order (packages)
  (let ((ordered nil))
    (labels ((place (package trail)
               (unless (or (member package ordered) (member package trail))
                 (dolist (needed (%packages-needed package packages))
                   (place needed (cons package trail)))
                 (push package ordered))))
      (dolist (package packages) (place package nil)))
    (nreverse ordered)))
```

`trail` is the list of packages we are in the middle of placing. Two
packages may need each other, and without the trail the function would go
round them for ever.

What does a package need? We first asked only which packages it uses, and a
reviewer pointed out that a program can name `hop.sound:with-music` without
using the package at all. The definitions themselves know better, so
`%packages-needed` goes through their forms and looks at every symbol of
another package. A macro, a class or a variable has to be there when the
file is loaded. A function called inside another function does not, since
nothing calls it until the program runs:

```lisp
(defun %needed-to-load-p (symbol definition)
  (let ((kinds (mapcar #'definition-kind (definitions-named symbol))))
    (cond ((and (null kinds) (not (fboundp symbol))) nil)
          ((set-difference kinds '(:function :generic-function :command)) t)
          (t (case (definition-kind definition)
               ((:function :command :presentation-method) nil)
               (:method (let ((name (car (definition-name definition))))
                          (eq symbol (if (consp name) (second name) name))))
               (t t))))))
```

This still leaves the reader, which refuses `hop.sound:beep` if there is no
such package yet, or if the name is not exported from it. So `system.lisp`
begins by making every package with its nicknames and exported names, and the `defpackage`
in each file finds its package there and completes it. What is exported is
what the package exports now, and an `export` you typed after the
`defpackage` is therefore kept.

A method can belong to two packages at once. If `hop` defines a method for
its own `level` on the generic function `hop.sound:play`, the browser lists
it with the function (chapter 132). In a file it has to stand with the class,
or `hop.sound.lisp` would name a class of a package that comes later. When
both packages are in one system, the method now belongs to the one it was
written in.

## What the text was missing

We tried the export on the Tower of Hanoi first, and the file it wrote did
not contain the puzzle's viewer or either of its commands. The world records a
definition when it evaluates a form that begins with a known defining
operator (chapter 84), and the table of those held Common Lisp's operators
and `define-system`. `define-viewer` and `define-command` are Quokka's own,
and they are macros. What the world had recorded was the `defclass` and the
`defun` they expand into, which have no text of their own, and a package's
text leaves out what has no text.

So the fault was older than the export. A package opened as text had never
shown its commands, and a commit made in chapter 138's viewer had not kept
a `define-layout`, which was not recorded at all. Nobody had noticed,
because a text with something missing looks like a text. The export was the
first thing to take the text away from the world that still held the rest.

The table now has Quokka's operators too: viewers, commands, layouts, inks,
presentation types and their methods. A viewer is recorded as the class it
is, so a viewer written again as a `defclass` is a new version of the same
definition. A command has a kind of its own, and since a command is also a
function, asking for the definition of a function of that name finds it.

Your own `def...` macro is still not in the table, for the reason chapter
84 gives: nothing in its name says what it defines. The definitions it
expands into are recorded without a text. (A macro that expanded into a
single `defun` was missed even there, because `eval` expanded it and the
`defun` in one go and never saw the form in between. It now expands one step
at a time.) The browser's text of the package
leaves them out, since there is nothing you wrote to show, but a file that
left them out would be a broken program. The export writes such a
definition from its form, as `(defun one nil 1)`.

## Code, and some data

The Rolodex has a variable `*cards*`, and the export writes its `defvar`
and not the cards. That is what a `defvar` in a file means: if there is no
value yet, use this one. Writing out the value of every variable would put
caches, counters and open viewers into the file with the code.

A game is different. You design its levels while it runs, by moving things
about, and `*levels*` starts as `nil` in the text. Exported that way the
game arrives with no levels. The value of that variable is part of the
program, and only you know that, so you say it:

```lisp
(defvar *levels* nil)
(save-with-value *levels*)
```

`save-with-value` does nothing but check that the name is a variable. The
world records it as a definition, and that record is the mark. It appears in
the package's text, it is committed and rolled back with the rest, and
taking it out of the text removes it. We considered an option on the
variable in the browser, which would have been a fact about the program that
its text did not show.

The values go into `values.lisp`, loaded last, when every class they need
exists. We first planned to fill the value in inside the mark itself, so
that a package stayed one file. But then loading the export would replace
the definition you wrote by one with a thousand numbers in it, and every
moved rock would be a change to the program's text.

## Writing a value

Here is the file for a game with two levels, where the first knows the
next, and a variable that holds the level being played:

```lisp
(in-package #:hop)

(let (level-1 level-2)
  (setq level-1 (allocate-instance (find-class 'level)))
  (setq level-2 (allocate-instance (find-class 'level)))
  (setf (slot-value level-2 'name) "Cave")
  (setf (slot-value level-2 'rows) '("#####" "#...#"))
  (setf (slot-value level-2 'next) nil)
  (setf (slot-value level-1 'name) "Beach")
  (setf (slot-value level-1 'rows) '("....#" "..#.."))
  (setf (slot-value level-1 'next) level-2)
  (setf *levels* (list level-1 level-2))
  (setf *current* level-1))
```

It is ordinary Common Lisp, and it is a program that makes the value
again. A list of numbers or strings can be printed and read back, but an
instance prints as `#<LEVEL>`, which cannot be read. A compiler meets the
same problem when a program has an object as a constant in its code and has
to put it into a compiled file, and Common Lisp has an answer for it that
we use as it is. The generic function `make-load-form` is asked about the object
and returns two forms: one that makes it and one that fills it in. There are
two because of circles. If each level pointed at the other, neither could be
finished first, but both can be made empty and then filled.

A list can be in a circle too. In a game where every monster knows the list
of all monsters, the list cannot be made before its elements, nor they
before the list. We refused this at first, with the message that the list
was needed to make itself. Now a list or an array that is part of a circle
is made at its full length, `(make-list 3)`, and filled with `replace`, as
an instance is.

`make-load-form` has no method for instances of your classes. The standard
leaves that to you, since only you know whether copying the slots is the
right way to make one again, and `make-load-form-saving-slots` writes the
usual answer. An export that needs a method and has none stops and shows
you the one to write.

What a variable holds is a graph, not a list of separate things. `*current*`
is one of the objects in `*levels*`, and if each were written by itself the
friend's game would play a level that is not in the list. So the values are
gone through twice. The first pass visits every object reachable from any
marked variable and counts how often it is met. The second writes them, and
an object met more than once is made once, under a name, in a `let` around
everything. This is how the printer finds shared structure (chapter 52),
and lists and vectors that hold nothing but data are left to the printer,
with its `#1=` labels.

The number of objects brought two limits with it. One `let` in Quokka binds at
most 256 names, so a game with 300 linked objects was exported without a
complaint into a file that could not be loaded. The names are now spread
over one `let` inside another. And a list of a thousand monsters linked by a
slot, each written inside the form of the one before, would be a form a
thousand levels deep. An object more than four levels down is given a name
too, although it is needed only once, and the file stays flat.

The label works only within one form, since the reader forgets its labels at
the end of each. Our first version wrote one `setf` for each variable, and
two variables holding the same list came back holding two equal lists. Now
the export notes when a second variable meets an object the first one did,
and puts both into one `progn`.

There was a second difference of the same quiet kind. In Quokka a string
that was read from source is a literal and cannot be changed (chapter 24
tells why). A level made of strings, whose characters the game changes when
a rock moves, was written as `"..#.."` and read back as a literal, and the
first move after loading was an error. A string that can be changed is now
written as `(copy-seq "..#..")`, which makes one that can, and a string
that was a literal stays one. The machine has no primitive that tells the two
apart, so the export tries:

```lisp
(defun %writable-string-p (string)
  (handler-case (progn (setf (char string 0) (char string 0)) t)
    (error () nil)))
```

Writing a character over itself changes nothing, and a literal refuses even
that.

## When a value cannot be written

A closure has no text to print and no form that makes it again, since what
it holds is the variables of a call that is long over. If a level has one in
a slot, the export stops:

> This cannot be exported:
> \*LEVELS\* → element 0 → #\<LEVEL Beach\> → slot AT-END → #\<function LAMBDA\>
> a function is written by its name, and this one is not what a name means:
> a closure, or one since redefined.

The first line is the way from the variable to the object. Without it you
would know that some closure somewhere in a thousand objects is in the way.
The walk keeps the path as it goes, one step for each element, key or slot,
and the error takes a copy. The code is checked as well as the values: a
definition that has no text is written from its form, and a form made by a
macro or by `eval` can hold any object as a constant. A symbol of a package outside the system is
refused in the same way, because your friend's reader would not know the
package.

Everything is made in memory before the first file is written. An export
that wrote the code and then failed on the values would leave files behind
that look like a program.

## Data that stays

Your cards are private, and the Rolodex says so in its design: a `card` is a
`private-object`, and `*cards*` is a store made with `:private t` (chapter
116). Until now that was only a statement. The export is what gives it an
effect, through one generic function that it calls on every instance it
meets:

```lisp
(defgeneric object-for-export (object))
(defmethod object-for-export ((object t)) object)
(defmethod object-for-export ((object private-object))
  (error 'private-object-exported :object object))
(defmethod object-for-export ((store store))
  (if (store-private store)
      ;; Not made by `make-store`, which would enter it among the world's.
      (%make-store :name (store-name store) :journalled (store-journalled store) :private t
                   :undo-limit (store-undo-limit store))
      store))
```

It answers what an export writes in place of the object. For most objects
that is the object. A private store answers an empty store of the same
kind, so a Rolodex marked `(save-with-value *cards*)` arrives with nobody in
it. A private object answers with an error.

The error matters when a card is reached some other way. Suppose the Rolodex
also keeps the cards you looked at last in `*recent*`, and you mark that
variable without thinking about it. The export stops with `*RECENT* →
element 2 → #<CARD John McCarthy>`. We could have left the card out and
gone on. Then the program your friend received would have a hole in it that
yours does not have, and you would never learn that you had marked a
variable full of other people's addresses.

A program can add methods of its own. One for a `player` could answer a copy
without the player's name, or only the keyword `:somebody`. That second one
caught us. A list whose parts can all be written as data is written as one
quoted list, and the export quoted the list it had been given, with the
player still in it, and not what the methods had answered. It now quotes the
answers. The mistake was made while repairing another, and only a second
review of the repair found it.

This protects you from giving something away by accident. It cannot protect
you from a program written to do so, since a program that wants to leak its
cards has only to make them ordinary objects.

## One file to save

A page can offer the person a file to save, but only one at a time, and a
browser asks before it lets a page save several. So the world sends all the
files in one message, `(:download-files "hop.zip" (name text) ...)`, and the
page puts them into a zip archive. The files are small, and the zip format
allows a file to be stored without compressing it, so the page needs no
library: `zip.js` writes a header before each file, a directory at the end,
and a checksum for each, about eighty lines in all. Making the archive in
Lisp would have worked too, but the message carries text, and an archive is
bytes.

The files are also kept on the world's own file host, under the same names,
so an export can be looked at, or loaded, without leaving the world. An
export typed as a listener form is run again when the world is reopened,
like every listener form (chapter 117). It then writes its files again and
sends the page nothing, or every reload would save another `hop.zip`.

## What did it cost?

No Rust, but one part that belongs elsewhere. Quokka has no pretty printer,
and a level's rows on one line of two thousand characters cannot be read or
compared, so `export.lisp` lays its forms out in lines itself. When Quokka
has a pretty printer that code should go.

Recording Quokka's own operators made the table every evaluated form is
looked up in seven entries longer, and `eval` asks at each step of an expansion,
which costs each form 48 steps. Choosing
a package in the browser costs 2% more, because it now lists what it left
out.

The test that matters is `an_exported_system_loads_in_another_world`. It
exports a system from one world, loads the files in a second that has never
seen it, and asks both the same questions: names, what is shared with what,
whether a fill pointer survived. The answers have to be the same text. A
reviewer reading the code then found ten more cases that it did not cover,
the 256 names and the monsters among them, and each has its test now. The
test found that `#'car` could not be exported, because the machine's own
functions do not know their names, and now their names are looked for in
`COMMON-LISP`.

The test of the page, which types the Rolodex in and uses it, now ends by
exporting it. It looks for the program in the archive and for John McCarthy,
who must not be there. The first time it ran, the world hung before the
export began. The command line asks of every command whether its argument
can be typed, which is a question for `subtypep`, and `subtypep` never
returned for `card`. It took a class for one made by `defclass` only if its
metaclass was one of the four Quokka starts with, and `card` has a metaclass
of its own, `stored-class`. Any other class it looked up by name, found the
same class, and looked it up again. Until then *Start Application rolodex*
typed on the command line would have hung in the same way, and nobody had
typed it after typing the whole tutorial in (#342).

## What is still missing?

Only definitions and marked values are written. A form that defines
nothing, such as a `push` onto a list of plug-ins, took effect in your world
and is in no package's text, so it is not in the files. Neither is the call of your own defining macro: what
it defined is there, and any other effect it had is not.

Writing the values is slow. The work grows in step with their size, but it
is about 1,200 steps of the machine for each character, and nearly half of
that is the printer. An export of a thousand objects takes some ten seconds
(#343).

A system does not say which other systems it needs, so an export of one that
uses another's packages loads only where those exist. Files that have come
from someone else can be loaded, and nothing yet compares them with what a
world has, definition by definition; that comes with a system's home (#330).
And your friend needs Quokka. A program for someone who does not have it is a
web page, which is the second half of this step.
