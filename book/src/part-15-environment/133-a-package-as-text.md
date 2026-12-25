# A package as text

> *Where this fits.* Chapter 131 gave a definition an editor of its own,
> and chapter 132 a browser that lists every package's definitions. Both
> work on one definition at a time. This chapter opens a whole package as
> one text, the way a file would hold it, so that several definitions can
> be changed together and put in another order, and installing the text
> does to the world exactly what was done to the text. It is also the text
> a system's export writes, one file per package (chapter 139).

*Status: done, step B2 of phase 7 (#334). Writing this text to a home
directory on each commit is step G (#330) and is not built yet.*

## Why one text

Some changes do not fit one definition. Rename `price` to `cost` and every
caller must change with it; split a function in two and the new one must
come before its first caller. With one editor per definition you open
five editors, change each, and install them in the right order yourself.
In a file you change the five places and load it.

The design keeps files in exactly this role (*The world is a database of
definitions* in `docs/design.md`): the world is the truth, and a file is
how many definitions are changed in one go. So *Open as Text*, in the
browser's bar or on a package's presentation, opens a viewer holding the
package as a file would: its `defpackage`, an `in-package`, and every
definition whose home is the package, each with the comments above it, one
blank line between them. Only a person's packages open this way. The
system's packages already are text, their files in `lisp/`, and changing
the system is a question of its own.

The text is made by the world from its definitions, which keep their text
(chapter 84). It is a view, as a dump of a database is a view of its rows,
and that decides everything about installing it: an install has to turn
whatever was done to the view back into changes to the rows.

## A definition's place

The first thing the text needs is an order. A package must remember the
order of its definitions, since a `defmacro` has to come before its first
use and a `defclass` before the methods on it, and the design proposed the
order they were made in. Chapter 132's browser listed a person's
definitions by their numbers, which count up as definitions are made.

Writing the text showed what that order does to an edited definition. A
definition is never changed in place: installing `price` again makes a new
definition object, and the old one becomes its version (chapter 84). The
new object gets the next number, so the moment you changed `price`, it
moved to the end of its package. In the browser that was hard to notice,
since each kind is listed under its own heading; in a text, the function
you edited would have jumped to the bottom of the file.

We could not simply let the new definition take the old one's number,
because the number means something else as well. The definition editor
finds what an install made by looking for numbers past the count it took
before (chapter 131), and recompiling stale definitions follows the order
they were made in. So a definition gained a second number, its place in
its package's order (`definitions.lisp`):

```lisp
   ;; Its place in its package's order (#334), which the browser lists and
   ;; a package's text is written in: a new definition's number, kept by
   ;; the definitions that replace it, so that changing a function leaves
   ;; it where it was; `order-definitions` moves it.
   (order :initarg :order :initform 0 :accessor %definition-order)))
```

When a definition is recorded, a new one takes its own number as its
place, and one that replaces a person's definition keeps the place of the
one it replaces:

```lisp
                                     :number number
                                     ;; A person's definition
                                     ;; replaced keeps its place.
                                     :order (if own (%definition-order own) number)
```

The browser now sorts a person's definitions by this place.

## Installing is a comparison

Installing the text could mean loading it: run every form, as `load` does
with a file. That would make every definition in the package a new
version each time, whether you touched it or not, and a `defparameter`
would set its variable back to its first value on every install. So the
viewer compares instead. It cuts the text into its top-level forms, each
with the comments that belong to it, and finds out for each one whether
the world already has a definition with exactly that text:

```lisp
    (dolist (stretch stretches)
      (multiple-value-bind (kind name) (%definition-key (first stretch))
        (cond ((null kind)
               (unless (%own-in-package-p (first stretch) package)
                 (return-from %package-install-plan
                   (format nil "~A defines nothing, and a package's text holds only definitions."
                           (%first-line (second stretch))))))
              ((member (cons kind name) keys :test #'equal)
               (return-from %package-install-plan
                 (format nil "~A is defined twice." (%first-line (second stretch)))))
              (t
               (push (cons kind name) keys)
               (let ((now (gethash (cons kind name) %definitions))
                     (shown (find (cons kind name) (%text-shown viewer)
                                  :key #'definition-key :test #'equal)))
                 (cond ((and now (equal (definition-text now) (second stretch))))
                       ((and now shown (not (eq now shown))
                             (equal (definition-text shown) (second stretch)))
                        (push (cons kind name) kept))
                       (t (push (second stretch) run))))))))
```

A **stretch** is one top-level form of the text with its own comments,
the unit the margin labels and the install compares. `%definition-key`
says what a form defines, `:function` and `price`, the way the world files
it. A stretch whose text is new or changed is added to `run`, and only
those are installed.

The middle case came from the review of this step. Open the text, change
`price` at the listener, then change `tax` in the text and install: the
text still holds the old `price`, which differs from the world's, and the
first version ran it, undoing the change made at the listener without a
word. A stretch whose text is still what the text showed (`%text-shown`,
the definitions it was made from) was not changed here, so it is now
`kept`, left alone, and the title goes on saying that a definition was
changed elsewhere since the text was made. *Revert* takes the new text.

The comparison is only as good as the cutting, because a stretch that was
not changed must cut to exactly the text the world recorded for it, or
every install would think everything had changed. So the viewer cuts the
text the way the listener reads a form: from a string stream that notes
where each form began, with the same function that cuts a definition's
text when it is recorded, `%place-text-cut`, which decides which comments
are a definition's own (chapter 84). It reads with `*read-eval*` false,
since this is a second reading of text the listener will read again, and a
`#.` in it must not run twice.

Two kinds of stretch are refused before anything runs, with the reason on
the viewer's status line. A form that defines nothing, `(print 1)` say,
has no place in a database of definitions: it would run once and be gone
from the text the next time it is made. The one exception is the
`in-package` of the package itself, which every file of it begins with.
And a definition that appears twice is refused, since the install could
not tell which one you meant.

What is installed is then one listener entry, read in the package, as the
definition editor's install is (chapter 131): only the changed stretches,
in the text's order, with *from the text of SHOP* under it. Each defining
form in the entry records itself with its own text, so each changed
definition gets its own new version, as the design asks. We chose one
entry over one entry a stretch because a mistake in the third of six
stretches then stops in the debugger as `load` would stop, with nothing
queued behind it.

## Taking a stretch out

Delete `(defvar *rate* 2)` from the text and install. If the install only
ran what was in the text, `*rate*` would still be in the world, and would
be back the next time the text was made from it. A view in which deleting
a row does not delete it is lying, so a stretch taken out removes its
definition. Smalltalk's browser does the same when you remove a method,
and the nearest Common Lisp practice is SLIME's *Undefine Function*, which
calls `fmakunbound`.

The removal is a form in the install's entry, ahead of the definitions, so
that the listener journals it and a reload runs it again with the rest:

```lisp
(quokka-debug:remove-definition '*rate* :variable)
```

`remove-definition` undoes what the definition made as far as Common Lisp
has an operator for it: `fmakunbound` for a function, generic function or
macro, `remove-method` for a method, `makunbound` for a variable, and
taking the name away from a class or condition. A variable stays special,
which CL has no way to undo; SBCL cannot undo it either. A constant, a
type, a structure and a few rarer kinds have no such operator at all, so
an install that would remove one is refused and says to put the stretch
back. So is taking out the package's own `defpackage`, which would delete
the package. Removing a definition can lose data, the cards a variable
holds, so *Install* asks first and names what it will remove.

## Moving a stretch

Moving a stretch changes the package's order, and the place of each
definition has to be told to the world. Once more this is a form in the
entry, `order-definitions`, written only when the order the install would
leave is not the text's. The definitions that exist keep their places, and
the new ones come after them as they are made; if that already agrees with
the text, no form is needed. Adding a function at the end of a package, or
changing one where it stands, needs none. Moving one, or adding one in the
middle, ends the entry with:

```lisp
(quokka-debug:order-definitions '((:class item) (:variable *rate*) (:function price)))
```

The definitions named share out the places they held among themselves, in
the new order, so a definition not named, one with no text of its own,
keeps its place:

```lisp
(defun order-definitions (keys)
  (let ((definitions
          (mapcar (lambda (key)
                    (or (gethash (cons (first key) (second key)) %definitions)
                        (error "~S names no ~(~A~) of yours." (second key) (first key))))
                  keys)))
    (mapc (lambda (definition order) (setf (%definition-order definition) order))
          definitions
          (sort (mapcar #'%definition-order definitions) #'<))
    (setq %definition-count (+ %definition-count 1))
    nil))
```

We considered keeping creation order as the only order, and re-running
every stretch from the first one moved, so that they would be made again
in the new order. That would have made editing the first function of a
package re-run the whole package, `defparameter`s included.

## A margin beside the text

The design asked for "a bar marking each definition and its version". It
is a margin at the left of the editor, with `PRICE v2` level with the line
where `price`'s stretch starts, and a dot and the accent colour on a
stretch you have changed and not installed.

The margin is the page's work, and the reason is the cost of a keystroke.
The world could cut the text into stretches again after every key and say
which have changed, but that means reading the whole package each time,
which costs far more than one key should. So the world gives the margin
once, as a property of the editor, a list of `(start label)` with the
start counted in characters, and gives it again only when the text is
made, installed or reverted. In between, the page keeps the margin up to
date itself.

The page has to answer two questions after every edit: where each stretch
starts now, and whether its text is still what it was. The second is easy
once the first is known, since the page kept each stretch's text when the
margin came. The first is a small instance of what text editors call
mapping positions through a change: given the text before and after an
edit, move each remembered position so that it stays next to the same
characters. If the edit replaced the characters from `from` to `to`, a
position after `to` moves by the difference in length, and a position
before `from` stays.

The textarea does not say what an edit was, only the text after it, so
the page compared the two texts: the characters they share at the start
and at the end are unchanged, and what lies between was replaced. Our first
version did just that, and the test that deletes a whole stretch failed.
Deleting `(defun b () 2)` from in front of `(defun c () 3)` leaves a text
whose start agrees with the old one well into `(defun `, the first seven
characters of both stretches, so the comparison decided that the edit
began inside `c`'s first line, and `c`'s label moved to the wrong place.
The texts alone cannot tell the two readings apart. The page, though,
knows where the selection was just before the edit and where the caret is
after it, and typing always replaces the selection and leaves the caret
after what it typed. Those two bound the comparison (`renderer.js`):

```js
export function shiftMargin(margin, before, after, start = Infinity, end = 0, caret = Infinity) {
  if (before === after) return margin;
  const most = Math.min(before.length, after.length);
  const fromAtMost = Math.min(most, start, caret);
  let from = 0;
  while (from < fromAtMost && before[from] === after[from]) from += 1;
  const sameAtMost = Math.min(most - from, before.length - end, after.length - caret);
  let same = 0;
  while (same < sameAtMost && before[before.length - 1 - same] === after[after.length - 1 - same]) same += 1;
  return shiftMarginBy(margin, from, before.length - same, after.length - same - from);
}
```

`start` and `end` are the selection the page noted in the textarea's
`beforeinput` event. An edit the world makes, an indentation by Tab say,
comes with its range already (chapter 119), and moves the margin by that
range directly.

The labels are placed by the layer behind the textarea that draws the
text with its delimiters marked (chapter 119). That layer wraps lines
exactly as the textarea does, so the page puts an empty span in it where
each stretch starts, reads the span's height on the page, and draws the
label there. An empty span takes no room, so it cannot change how a line
wraps. When the tile's width changes, the text wraps afresh, and the page
places the labels again.

## Which package is a method in?

Writing a package's text turned up a gap in chapter 132's answer to which
package a definition belongs to. A method was listed with its generic
function, so a person's `print-object` method for `item` was listed under
`COMMON-LISP`, where `print-object` lives, and would have been missing
from `shop`'s text. A person's method on one of the system's generic
functions, `print-object` or a viewer's `viewer-input`, is now listed in
the package its text was read in, with the program it was written for.
The system's own methods stay with their generic functions.

## What did it cost?

Four commands joined the list every viewer's commands are chosen from,
and the step benchmark's forms that look through it for each row of a
hundred cost 1.1% more steps (chapter 101). Choosing a package in the
browser costs 0.7% more, for the place each row is sorted by and a gap
between the browser's two columns, which a long package name had run
into. Each definition is one slot larger. The renderer gained a margin, the
first thing it draws that the world does not send again on every change.

The constraint that matters more is the one the text inherits from the
database. A text holds definitions and nothing else, so the habits of a
file that are not definitions, a `(setf (gethash ...))` at the top level,
a `declaim`, are refused, where `load` would run them.

## What is still missing

A comment that belongs to no definition, one with a blank line between it
and the next form, is not kept: the world has nowhere to keep it, and it
is gone the next time the text is made. The design gives a file's opening
comments to its package, and the package has no place for them yet. A
definition that a person's own macro made inside a `progn` has no text of
its own and so no stretch, and the macro call that made it is not in the
text either; an export writes it from its form (chapter 139). Until that
chapter's step a viewer, a command and a layout were missing from the text
too, for the same reason. A text that uses `#.` does not install, since it is read with
`*read-eval*` false. A line typed directly in front of a stretch's first
line counts as the stretch before's, so the dot appears on the wrong one
until the install, which cuts the text properly. A system (chapter 136)
cannot yet be opened as one text of all its packages.
