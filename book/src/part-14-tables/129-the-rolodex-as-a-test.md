# The Rolodex as a test

> *Where this fits.* Phase 6 ends at a tutorial that runs as written, as
> phase 5 did (chapter 121), and phase 6's is the Rolodex: a card index
> with a search bar, a table of cards, an editor whose fields check what
> you type, and a layout with a slot for each. Chapters 122 to 128 built
> what it stands on. This chapter reads the tutorial once more as a list of
> claims, turns it into a test, and tells the one thing the test found that
> no earlier test had: a reload that could not open a viewer.

*Status: done, issue #270. Phase 6's gate is met (3 Dec 2026), minus
systems and export, which are phase 7's; systems came with step D (#327,
chapter 136).*

## What the tutorial claimed

The Rolodex tutorial was written in phase 4, before any of it could run,
to find out what writing a small application with lists and forms should
feel like. The review after phase 5 (#211) read it against the system and
listed five sentences that could not be true whatever phase 6 built
(#270). Two of them, a key given as a character, `(#\n)`, and a row's
button given its card as a second argument, had become true on the way,
because step E built commands and keys to the tutorial's shape (chapter
125). The
other three needed changes to the tutorial, to the system, or to both.

The first was a message. Section 3 changes a card outside a transaction to
show what the store says, and the tutorial printed *The card Ada Lovelace
is in the journalled store \*CARDS\**. A store does not know the name of
the variable that holds it, so the store made by the tutorial's
`(make-store :private t :journalled t)` could only say "a journalled
store". We gave `make-store` a `:name` for people to read, gave the
tutorial's store the name of its variable, and worded the message for a
store with a name and for one without:

```lisp
(defun %store-label (store)
  (let ((kind (if (store-journalled store) "journalled store" "store")))
    (if (store-name store)
        (format nil "the ~A ~A" kind (store-name store))
        (format nil "a ~A" kind))))
```

The second was about drawing. Section 5 said that `present` draws a card's
name; it draws whatever `print-object` writes, `#<CARD Ada Lovelace>`, until
the card's type has a presentation method that says otherwise (chapter
112). The tutorial now defines one, of two lines, and explains it. That
changes one thing a reader sees later: the listener shows its values as
presentations too, so a card it returns after section 5 appears as just
its name. The tutorial says so where it first prints a card.

The third was in the package. Section 8 showed the phase 7 system
definition naming `rolodex:rolodex-layout`, and the tutorial's own
`defpackage` did not export that name, so the form was a reader error
before it was anything else. The package exports it now.

Reading it ourselves turned up two more. The editor checks that a name is
not taken with `name-free-p`, and the tutorial admitted in a parenthesis
that "the full version skips the card being edited", without showing it.
Editing Ada and keeping her name is the commonest case there is, so the
tutorial now shows the full version, which takes the card being edited as a
second argument, and the field's `:check` is a small function that passes
it along.

The other was what the listener says while the program goes in. Sections 6
and 7 use `editing-p`, `open-editor` and `name-free-p` before they are
defined, in section 7, section 8 and at the end of section 7, and the listener warns about each, as SBCL does, in
case the name is a typing mistake. We could have moved the definitions up,
but the order is the tutorial's argument: the list first, then the
commands that need an editor, then the editor. So the tutorial keeps its
order and says what the warning means the first time one appears.

Finally, systems. As in chapter 121, *New System*, `define-system` and
*Start Application* were the environment proper, phase 7's, and not built
yet. So the program was typed into the listener, and the tutorial ended
section 8 with the two forms that *Start Application* would one day stand
for:

```lisp
(open-layout 'rolodex-layout)
(open-viewer 'card-list :slot :main)
```

Chapter 136 built systems. Section 1 now makes the package with *New
System rolodex*, and section 8 follows the two forms with the system's
definition and *Start Application rolodex*, which opens the same layout on
a desktop of its own. The gate still types the program as forms, the
`defpackage` and the two forms included, and keeps the Rolodex beside the
listener; systems have tests of their own.

## The gate

`scripts/smoke-wasm.mjs` runs the gate as it runs the Tower of Hanoi's. It
loads the world built for the browser into the page's own code, without a
browser, takes the program from `tests/tutorials/rolodex.lisp`, and types it
into the listener form by form, as a person would, through the same
messages the page sends. It then checks the answers the tutorial prints,
clicks the buttons it mentions, and compares each tile with the text the
tutorial describes. The renderer's model can write a tile as text, a
button in braces, one that does not apply in dashes, a field in brackets
with `!` and its complaint after it, so that the screen with the bad phone
number in section 9 is checked as

```
== Edit John McCarthy == {-Save-} {Cancel} {Zoom} {Split} {Close}
| Name | [John McCarthy] |
| Phone | [650 723 227x]!A phone number is digits, spaces and + - ( ). |
| Email | [] |
| Notes | [] |
```

The gate also asks that the program goes in with exactly the three
warnings the tutorial explains, and ends with section 10: the class
redefined with a birthday, the card held in a variable before it still the
same object afterwards, and the editor showing the new field.

## The reload that could not open a viewer

The gate's other half is that the Rolodex survives a reload. Chapter 117
described how: the world opens its last snapshot and replays the journals
written since, which hold every form the listener finished, with the
host's answers to it. A test in `crates/quokka-wasm/src/unit/lib.rs` types
the program, adds two cards, opens the layout and the list, deletes Ada
through the button and its question, and then opens a second world from
the same journals. The second world had no list. Its listener showed the
form `(open-viewer 'card-list :slot :main)` with a note under it, *not run
again after the reload: it asked for something it did not ask for the
first time*, and the form `(open-layout 'rolodex-layout)` was not in the
listener at all.

The note was the easy part to explain. A replayed form is given back the
answers the host gave it the first time, and this one had asked for a line
of input, which it never did the first time. The only thing in the form
that reads a line is the debugger, so the form had signalled an error, and
we made the replay record which one: *There is no slot :MAIN on the
surface*. When `open-viewer` ran again, the layout was not there yet.

The missing `open-layout` explained why. Opening a layout changes the
records on the screen, and only the command loop may touch those (chapter
110), so `open-layout` posts the work to the command loop and waits until
it has been done. During a reload the command loop is the main process,
and the main process was waiting too: replay runs each form in a thread of
its own and waits for it with `join-thread`. Each was waiting for the
other. That is a **deadlock**, and Quokka's scheduler notices one when the
last process that could run parks; it signals `thread-deadlock` in the
main thread (chapter 104). The replay caught the error, wrote it to the
host's error console, and went on with the next form, which was
`open-viewer`. The layout was placed only later, when the environment
started and its command loop found the work still in the queue, which is
why it was on the screen with nothing in it.

No earlier test had replayed a form that waits for the command loop and
then a form that needs what the first one did. The reload tests before this
one replayed definitions, values, the clock, lines read and files written,
and none of those touches the screen.

We considered three ways out. `open-layout` and `open-viewer` could post
their work and not wait, as they did before chapter 110; but then the
layout would not exist when the form that opened it returns, at the
listener as well as on replay, and the next form could not count on it.
Replay could run each form in the main process instead of a thread; but
the thread is what lets Stop, or the form's step allowance (chapter 117),
give up one replayed form and go on with the next (#223), and what binds the host's answers for that form alone. Or the
main process, while it waits for a replayed form, could do the command
loop's work. We chose the third, since it makes a reload do what the
listener did the first time, when the command loop was running beside the
form:

```lisp
(defun %replay-listener-form (text before answers)
  (let* ((package (or (and before (find-package before)) (find-package "COMMON-LISP-USER")))
         (result (list :given-up))
         (finished (vector nil))
         (allowance %replay-step-allowance)
         ...
         (thread (make-thread (lambda ()
                                (%process-allow-steps (%current-process) allowance)
                                (unwind-protect
                                     (setf (car result) (%replay-form text package answers))
                                  (setf (svref finished 0) t)
                                  (%process-wake %posted-thunks)))
                              :name "replaying a listener form")))
    (do () ((svref finished 0))
      (%wait-until (lambda () (or (svref finished 0) (svref %posted-thunks 0)))
                   :on %posted-thunks)
      (dolist (entry (%take-posted)) (%run-command (car entry))))
    (join-thread thread :default nil)
    (cond ((eq (car result) :done) nil)
          ((%process-allowance-spent-p (thread-process thread))
           (format nil "it did not end within ~:D steps" allowance))
          ((eq (car result) :diverged)
           "it asked for something it did not ask for the first time")
          (t "it did not finish"))))
```

Three things in it are later than this chapter's step. The thread gives
itself its step allowance as its first act: given by the main process after
`make-thread`, it raced the scheduler, and a slice that ended between the
two let the thread run uncounted, so where a form was given up depended on
the host's slice size. Each posted entry is a pair, the thunk and whether
to redraw after it, so the loop runs its `car`. And the function no longer
answers only whether the form finished. It answers nil when it did, or a
sentence saying why it was given up, which the listener shows under the
form as "not run again after the reload", with the reason.

The main process runs only what the form posts. It reads no events, since
events are not replayed (chapter 117), and it draws nothing, since the
surface is shown once replay is over. A process waits on one object, so
both the form's end and a post wake the same one, the queue: the thread
does it as it finishes, and `post-to-command-loop` now does it every time
it posts. A wake that finds nobody waiting costs a few steps, which is the
price of that line on every post.

## What did it cost?

No Rust, and little Lisp: the store's label, the replay loop above and one
wake. Most of the work was in the tutorial, which changed in every section
from 1 to 11, and in the gate, about two hundred lines of the smoke
script. The tutorial also lost two of its four pictures. They were drawn
before the system existed, and showed the Rolodex on a desktop of its own
and a card that the tutorial never adds; the two that still match what the
screen does are kept.

## What is still missing

Section 11 describes commits and export, and says that they are still
to come in phase 7. Section 9 says that a
reload brings back the cards and the layout. It does not promise the
search text or an open editor: those are made by events, which are not
journalled, and come back only from a snapshot taken after them, which the
page takes when the world has been idle for a moment.
