# An editor for one definition

> *Where this fits.* Every definition a world makes keeps its text, with
> the comments above it, and the definitions it replaced as its versions
> (chapters 84 and 118). The inspector shows that text (chapter 112), and
> the listener, the transcript of forms typed and their results (chapter
> 98), runs whatever is typed into it. Until this chapter the listener was
> also the only place to change a definition: you typed the `defun` again,
> or had *Edit* copy the old text into the listener's last form. This
> chapter gives a definition an editor of its own, where its text can be
> changed for as long as you like and installed when it is ready. It opens
> phase 7, the environment, and the browser of definitions in the next step
> is built on it.

*Status: done, step A of phase 7 (#324). The browser that finds a
definition to open is chapter 132 (#325), and a whole package opened as
one text chapter 133 (#334); structural editing is a later step of the
same phase.*

## Why the listener was not enough

Type a function of forty lines into the listener and get line thirty
wrong, and the listener offers two ways to put it right. Up brings the form
back into the editor at the bottom (chapter 119), where you mend it and
press Enter again, or *Edit* in the inspector copies the definition's text
there, which is what step #321 of phase 6 built as a stopgap. Either way
the form at the bottom is the only place to work. It holds one text at a
time, so a second definition you want to change while the first is half
done has to wait, and anything typed there is run by the next Enter, so an
unfinished change cannot be left lying open. The transcript fills with
every attempt, which is what a transcript is for, and a poor place to keep
the one version you are working on.

Smalltalk's browser and the Lisp Machine's editor, Zmacs, both worked the
other way round. You opened a method or a function in an editor, changed
it over as long as you needed, and then compiled that one definition into
the running system: *accept* in Smalltalk, *Compile Definition* in Zmacs.
The text being worked on and the code the world runs are two things, and
installing is the step that makes the first into the second. Chapter
*The environment, on paper* chose this order for Quokka, with Cmd-Enter as
the key that installs, and this chapter builds it.

The editor is a viewer like any other: a tile with a title and a command
bar, and inside it one Lisp editor holding the text, with Tab and Enter
indenting it as chapter 119 described, and a line under it that says how
things stand. *Edit* in the inspector's bar opens one, as do *Edit
Definition* on any definition, *New Definition* in the listener's bar, and
the standard function `ed`.

## Installing is running it in the listener

The first question was what pressing Cmd-Enter should do to the world. The
obvious answer is that the editor reads its text and evaluates it,
privately, and shows what happened in its own status line. We chose
instead to run the text in the listener, as a new entry above the form
waiting at the bottom, exactly as if it had been typed there.

The reason is everything the listener already does with a form. It
journals it: every form a listener finishes is written to the listener
journal, a log kept beside the world's last snapshot, with the answers the
host gave it, and after a reload it is run again, so that what it defined
is in the world again (chapter 117 and #219). It has the debugger in it,
so a mistake stops in the frame that made it, with its restarts offered
(chapter 98). And it shows what a form printed. An editor that evaluated
by itself would need its own journal, its own place for output and its own
debugger, and would be a second listener. Running the text in the real one
costs an entry in the transcript for every install, marked *from the
definition editor*, and while the listener is running some other form,
*Install* does not apply and says why, unless that form waits in the
debugger.

That left one thing to settle. The listener reads every form in its own
package, the one its prompt shows, and a form can move it to another, as
`in-package` does. A definition belongs to a package of its own: `price` in
package `shop` must be read in `shop`, or the text `(defun price ...)`
defines a different symbol, `cl-user::price`. Putting `(in-package :shop)`
in front of the text would read it right, and leave the listener in `shop`
afterwards, which nobody asked for. So a listener entry may now be
**pinned** to a package: it is read in that package, its prompt shows
`SHOP>`, and when it is done, the listener is in the package it was in
before. The entry keeps its package in a slot of its own, and the code
that runs once a form has finished treats a pinned one differently
(`listener.lisp`):

```lisp
(defun %entry-finished (listener entry package then sequence ended answers)
  (let* ((stream (%listener-stream listener))
         (output (listener-entry-output entry))
         (pinned (listener-entry-package entry))
         (was (listener-package listener))
         (before (or pinned was))
         ...)
    (if pinned
        ;; An entry read in a package of its own leaves the listener's.
        (setq package (listener-package listener))
        ...)
    (setf (listener-package listener) package)
    ...))
```

`package` comes in as the package the form left behind and goes out as the
one the listener will be in; `before` is the one the form was read in. Both
go into the journal, and the journal gained a ninth field, whether the
entry was pinned, so that a reload shows the entry with its note again.
An entry journalled before this step has eight fields, and is read as one
that was not pinned. *Run Again* on a pinned entry runs it pinned too.
`was`, the package the listener was in, came later: *New System* (chapter
136) runs an entry that is not pinned above the form at the bottom, and
when such an entry leaves another package, the prompt of the form at the
bottom is drawn again to name it.

With that, installing is short (`definition-editor.lisp`):

```lisp
(defun %install-edited (viewer)
  (let* ((text (copy-seq (editor-text (%edited-editor viewer))))
         (count %definition-count)
         (package (%edited-package viewer))
         (listener (%installing-listener viewer))
         (stream (%listener-stream listener))
         (then (lambda () (%install-finished viewer text count))))
    (cond ((%debugger-waits-p listener)
           (%show-edited-status viewer "installing, in the debugger")
           ;; The debugger's `install`: the package, and how many of the
           ;; lines after it are the text.
           (%enter-at-debugger listener
                               (format nil "install ~S ~D~%~A" (package-name package)
                                       (+ 1 (count #\Newline text)) text)
                               (lambda ()
                                 (when (funcall then)
                                   (push (list* (%reserve-journal-number) package text)
                                         (%listener-repairs stream))))))
          (t (%show-edited-status viewer "installing, in the listener")
             (%run-text-in-listener listener text package "from the definition editor" then)))
    (setf (%edited-installing viewer) (cons listener (%listener-thread listener)))))
```

The second branch is the one described so far. The first came later, for a
form that has stopped in the debugger, in this listener or another
(`%installing-listener`), whose repair belongs with it and not in an entry of
its own; chapter 141 tells why.

The listener runs each form in a thread of its own (chapter 110), so the
editor cannot wait for the answer: it hands the listener a function to
call in the command loop when the form is done, and goes back to work. The
focus stays in the editor.

## Which definition did it make?

When the form is done, the editor has to find out what it made. It cannot
keep the definition object it started from, because an install never
changes a definition: it makes a new one, and the old one becomes the
first of the new one's versions (chapter 84). So the editor knows its
definition by its kind and name, `:function` and `price`, and asks for
whatever the world has under those now.

That is not quite enough. A new definition's editor has no name yet, and a
person may change `(defun price ...)` into `(defun cost ...)` and install
it, which defines something else. We first thought of reading the text to
see what its first form defines, and gave that up for two reasons. Reading
it a second time would run any `#.` in it twice, since `#.` evaluates while
it reads. And a person's own defining macro, `(define-card-field ...)`, is
not a form the editor could recognise, though the definitions it expands
into are recorded like any other. The world already numbers every
definition it records, in order, so the editor takes the count before the
install, and afterwards looks for what has a number past it:

```lisp
(defun %definition-made-since (viewer count)
  (let ((own (and (%edited-kind viewer)
                  (find-definition (%edited-name viewer) (%edited-kind viewer)))))
    (if (and own (> (definition-number own) count))
        own
        (let ((first nil))
          (maphash (lambda (key definition)
                     (declare (ignore key))
                     (when (and (> (definition-number definition) count)
                                (or (null first)
                                    (< (definition-number definition) (definition-number first))))
                       (setq first definition)))
                   %definitions)
          first))))
```

Its own definition remade comes first; otherwise the first definition the
text made, which turns a new editor, or one whose text now defines another
name, into the editor of that definition. If nothing has a newer number,
the install did not happen, and the status line says that the listener
shows why. When it did, it says which version it made: *installed:
function in SHOP, version 2*.

## Edited, newer, and closing

The title says *edited* while the text differs from what was installed. The
page tells the world about every character typed, and redrawing every
viewer for every character once cost a list of a hundred rows two seconds a
keystroke (#167), so the editor compares the text on each
character, which is cheap, and answers that it used the event only when
the answer flips:

```lisp
(defmethod viewer-input ((viewer definition-editor) (event edit))
  (let ((edited (not (string= (editor-text (%edited-editor viewer)) (%edited-base viewer)))))
    (unless (eq edited (%edited-p viewer))
      (setf (%edited-p viewer) edited)
      t)))
```

The title also says when the world has a newer version than the one the
text came from, because someone defined `price` again at the listener or
in another editor meanwhile. Nothing has to notify the editor of that. A
tile's frame is drawn again after every event if what it shows has changed
(chapter 112), and the title is worked out each time by comparing the
definition the world has under the editor's kind and name with the one its
text came from. *Revert* puts back the installed text, the newer one if
there is one.

Closing an editor whose changes were never installed throws them away, so
*Close* asks first. *Close* is the platform's command, shared by every
tile, and when the Rolodex was built we decided that unsaved work is the
application's business and not the platform's (#128): the platform offers
the hooks, and each application decides what counts as unsaved. So the
platform gained one more hook, a generic function that *Close* asks before
it closes, answering nil by default (`ui-commands.lisp`):

```lisp
(defgeneric viewer-close-question (viewer))
(defmethod viewer-close-question ((viewer viewer)) nil)
```

and *Close* asks it:

```lisp
(define-command (close-tile :applies-to viewer :label "Close" :bar t
                            :when (%closable-p v) :confirm (viewer-close-question v))
    (v)
  "Close this tile; the last one stays, and a slot is left empty."
  (close-viewer v))
```

`:confirm` is the option chapter 125 gave commands for asking first: its
value is the question, or nil to run the command at once, and a question
is shown over the tile with the command's own label on the button that
goes ahead. The definition editor's method answers nil while there is
nothing to lose, and otherwise *Close without installing the changes to
PRICE?*. A program that calls `close-viewer` itself is not asked, since it
has decided already.

## Where an editor opens, and `ed`

An editor for a definition that already has one open is not opened twice;
the open one gets the focus. A new one goes beside the tile with the focus,
as `open-viewer` puts any viewer (chapter 112), unless the layout on the
screen has a slot named `:editor` (chapter 126), in which case it goes
there, but only if what is in the slot can give way: an empty slot, or an
editor with nothing left to install. Replacing an editor full of changes
would lose them without a word.

Common Lisp has a standard function for this, `ed` (CLHS 25.2), which
"invokes the editor" on a function name, or on nothing to start afresh;
what the editor is, is left to the implementation, and SBCL signals an
error when no editor has been set up to take the call. In Quokka,
`(ed 'price)` opens the definition editor on the function, generic
function or macro the name defines, or on its one other definition with
source, and `(ed)` opens an empty one in the listener's package. The
standard also allows a file name, which Quokka refuses with an error that
says it edits definitions, not files.

## What did it cost?

Three commands joined the list every viewer's commands are chosen from:
*Install*, *Revert* and *New Definition*. The step benchmark, which counts
the machine's steps for a set of forms (chapter 101), noticed. Two of its forms draw a hundred rows of presentations, and each
row looks through the whole list for the commands that apply to it; they
cost 0.9% and 0.1% more steps than before, and we wrote the new counts into
the baseline. The listener's entry grew a slot, and its journal a field.

The bigger cost is a constraint. Because an install is a listener entry,
it can only happen when the listener is free, or waits in the debugger:
while a long computation runs at the listener, no editor can install
anything. We took that over a
second evaluator, since a second evaluator would also want the debugger,
the journal and a place for its output, and those are the listener.

## What is still missing

When this editor was built, a definition could be found only through
something that showed it, the inspector or Alt-. on its name; the browser
of packages and definitions came in the next step (chapter 132), and the
systems in front of its packages are still to come. The editor edits text, with
indentation and completion, but has no structural commands that move
whole forms, as paredit does in Emacs. When it was built there were no
commits either, so nothing marked a definition as changed since the last
one; chapter 138 added commits, and the browser and the history viewer
mark the changed definitions, though the editor itself does not. An editor open when the tab reloads comes back
only if the world's last snapshot has it: the journal keeps every install,
and not the text you typed and did not install.
