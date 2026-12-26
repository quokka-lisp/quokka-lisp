# Tutorial: a Rolodex

> *Phase 6's gate* (#270), *and, in full, phase 7's* (#332). This tutorial
> was written before the environment existed, to find out what writing a
> small application with lists and forms should feel like, and it is now a
> test: `scripts/smoke-wasm.mjs` follows it from this file, giving every
> command, typing every block of code and comparing every answer with the
> one printed here, and checks each screen it describes; and a test of the
> browser's world reloads it and finds the cards and the layout again. All
> of it is built, except that an exported Rolodex does not yet keep the
> cards typed into it (#344). The decisions the tutorial led to are in
> `docs/design.md`, *Platform, libraries and applications*, and the Tower of
> Hanoi tutorial (`docs/tutorials/tower-of-hanoi.md`) introduces viewers,
> drawing and commands more gently.

In this tutorial you will write a Rolodex, a card index of the people you
know. It has a list of cards with a search bar, an *Edit* and a *Delete*
button on every row, a *New card* button above the list, and an editor with
*Cancel* and *Save*. It takes about an hour. Along the way you will meet
private data that is saved as you work, commands that take an object as
their argument, forms whose fields check what you type, and a layout that
gives an application a place of its own on the screen.

## 1. A package

A program of more than a few lines gets a system of its own to hold its
packages. Type this on the command line at the bottom of the screen:

```
New System rolodex
```

Quokka makes a package and a system, both called `rolodex`, by running three
forms in the listener, and opens the package's definition in an editor.
Change the definition to the `defpackage` below and press Cmd-Enter:

```lisp
(defpackage :rolodex
  (:use :common-lisp :quokka-ui :quokka-stores)
  (:export #:card #:card-list #:rolodex-layout))

(in-package :rolodex)
```

The `in-package` is what *New System* ran for you; if you would rather not
use the command, type both forms into the listener. Either way the
listener's prompt is now `ROLODEX>`, and every name you type from now on is
read in the new package.

`quokka-ui` is the platform: viewers, drawing, commands. `quokka-stores` is
a library built on it, for keeping data safe. The two never call each
other; your program is where they meet.

## 2. A card, and a store to keep them in

A card is a class with a slot for each thing you want to remember. Its
superclass, `private-object`, marks a card as yours, to stay in this world.
A Rolodex you export to give to someone (section 11) goes without your
cards, and Quokka refuses to export a card it finds anywhere else, in a
variable of your own, say.

```lisp
(defclass card (private-object)
  ((name  :initarg :name  :accessor name)
   (phone :initarg :phone :initform "" :accessor phone)
   (email :initarg :email :initform "" :accessor email)
   (notes :initarg :notes :initform "" :accessor notes))
  (:metaclass stored-class))

(defmethod print-object ((card card) stream)
  (print-unreadable-object (card stream :type t)
    (princ (name card) stream)))
```

The cards themselves live in a **store**, a collection that knows how to
keep its contents safe:

```lisp
(defvar *cards* (make-store :private t :journalled t :name '*cards*)
  "Every card in the Rolodex.")
```

`:private t` makes it a private store, which an export writes as an empty
one. `:journalled t` means that every change to it is written to the world's
journal the moment it happens, so a card you add survives a crash a second
later, long before the next snapshot. `:name` is only for people: the
store's messages call it by that name, and since the variable is the name
you will look for, it is the natural one to give. Try it in the listener:

```
ROLODEX> (store-add *cards* (make-instance 'card :name "Ada Lovelace"
                                                 :phone "020 7946 0018"))
#<CARD Ada Lovelace>
ROLODEX> (store-add *cards* (make-instance 'card :name "John McCarthy"
                                                 :phone "650 723 2273"))
#<CARD John McCarthy>
ROLODEX> (store-items *cards*)
(#<CARD Ada Lovelace> #<CARD John McCarthy>)
```

Each card is printed by the `print-object` method you wrote. (Once you have
done section 5, the listener shows a card it returns as just its name, the
way the Rolodex itself draws one; inside a list it is still printed.)

## 3. Change cards in a transaction

A journal records whole changes, not every write to every slot: *add this
card*, *change that card's phone number and email*. So a card in a
journalled store is changed inside a **transaction**:

```
ROLODEX> (with-transaction (*cards*)
              (setf (email (first (store-items *cards*))) "ada@example.org"))
"ada@example.org"
```

The `setf`s inside are ordinary. When the transaction ends, the store writes
all of them to the journal as one entry, which databases call *write-ahead
logging*: if the world stops at any moment, it opens again with all of the
change or none of it, never half. `(store-update *cards* card :email "...")`
is a shorthand for a transaction of one card's `setf`s, taking the same
keywords as `make-instance`.

The line `(:metaclass stored-class)` in `card` is what makes this work. It
gives cards a class that notices when one of their slots is written. Try
changing a card outside a transaction, as anyone would on their first day:

```
ROLODEX> (setf (email (first (store-items *cards*))) "ada@lovelace.org")

debugger invoked on a CHANGED-OUTSIDE-TRANSACTION in thread "listener form 33": #<CARD Ada Lovelace> is in the journalled store *CARDS*,
and was changed outside a transaction.

Type HELP for debugger help.

restarts (invokable by number or by name):
  0: [JOURNAL-CHANGE     ] Make this change through the store
  1: [CHANGE-UNJOURNALLED] Change it anyway, unjournalled
  2: [ABORT              ] Return to the listener.
  3: [ABORT              ] Terminate this thread.
0] 0
"ada@lovelace.org"
```

This is the debugger. The form has stopped where the error was signalled,
and the numbered lines, called *restarts*, are the ways it can go on; the
thread's number and the frame it shows under the restarts will be different
on your screen. Answering 0, or clicking that line, journals the change as a
transaction of its own, and the form finishes as if nothing had happened.
(The *Debug* button opens a tile that shows the functions that were running
and their variables, which this error does not need.) The store library
offers the first two restarts; the rule it enforces is its own, not the
platform's, and a program using a different kind of store would meet
different rules.

## 4. Finding cards

Searching is ordinary Lisp. `search` finds one sequence inside another, and
`:test #'char-equal` makes it ignore case:

```lisp
(defun matching-cards (text)
  "The cards whose name contains TEXT, in alphabetical order."
  (sort (remove-if-not (lambda (card)
                         (search text (name card) :test #'char-equal))
                       (store-items *cards*))
        #'string-lessp :key #'name))
```

`store-items` returns a fresh list every time, so `sort`, which may take
its argument apart, cannot damage the store. An empty search text is found
in every name, so `(matching-cards "")` is every card.

```
ROLODEX> (matching-cards "mc")
(#<CARD John McCarthy>)
```

## 5. The list

The list is a viewer. Its only state of its own is the search text:

```lisp
(define-viewer card-list ()
  ((search-text :initform "" :accessor search-text))
  (:title "Rolodex")
  (:minimum-size 360 240))

(define-presentation-method present (card (type card) stream view)
  (write-string (name card) stream))

(defmethod display-viewer ((v card-list) stream)
  (text-field stream (search-text v) :placeholder "Search names")
  (let ((cards (matching-cards (search-text v))))
    (if (null cards)
        (format stream "~&No card matches ~S." (search-text v))
        (formatting-table (stream)
          (dolist (card cards)
            (formatting-row (stream)
              (formatting-cell (stream) (present card 'card :stream stream))
              (formatting-cell (stream) (princ (phone card) stream))
              (formatting-cell (stream)
                (command-button stream 'edit-card card)
                (command-button stream 'delete-card card))))))))
```

Three things in it are new.

1. `text-field` draws an input field bound to a **place**, anything `setf`
   can write to, here the viewer's `search-text`. Each time you type, the
   platform runs one built-in command, *edit field*, which does the `setf`.
   A command runs, the viewers redraw, and the list shrinks as you type. You
   wrote no command for it. The field keeps its cursor and selection across
   redraws, because it is the same output record each time.
2. `formatting-table` lays out rows and cells and works out the column
   widths, so the phone numbers line up without your measuring anything.
3. `command-button` here takes an argument, the card on that row. Edit and
   Delete belong to a row, not to the tile, so they are placed inside the
   content; that is what `command-button` is for. Commands that belong to
   the whole tile go in its command bar.

`present` draws a card as a **presentation**: what you see on the screen
remembers the object it stands for, so you can right-click any name to
inspect the card. How a card looks is up to the presentation method above
it, which writes its name; without one, `present` would print the card with
`print-object`, `#<CARD Ada Lovelace>` and all. The listener presents the
values it shows the same way, which is why a card it returns from now on
appears as just its name.

## 6. The commands of the list

```lisp
(define-command (new-card :applies-to card-list
                          :label "New card" :bar t :keys (#\n)
                          :when (not (editing-p)))
    (v)
  (open-editor nil))

(define-command (edit-card :applies-to card-list :label "Edit"
                           :when (not (editing-p)))
    (v (card 'card))
  (open-editor card))

(define-command (delete-card :applies-to card-list :label "Delete"
                             :confirm (format nil "Delete ~A?" (name card)))
    (v (card 'card))
  (store-remove *cards* card))
```

The first two answer with two warnings:

```
WARNING: undefined function: EDITING-P
WARNING: undefined function: OPEN-EDITOR
NEW-CARD
```

Both functions come later, `editing-p` in section 7 and `open-editor` in
section 8, and the listener
tells you that you used a function it does not know yet, in case you
mistyped its name. The command is defined all the same, and once the
functions exist the calls find them. SBCL
says the same thing in the same situation, as a style warning.

`new-card` has `:bar t`, so it sits in the tile's command bar above the
list, beside the zoom and close decorations, and the key `n` runs it while
the list has the focus.

`edit-card` and `delete-card` take a second argument of presentation type
`card`. That is what lets the row buttons pass their card, and it gives you
more for nothing: right-click any card anywhere on the screen and *Edit*
and *Delete* are in its menu, and typing `Delete Card` in the command line
waits for you to click the card you mean.

`:when (not (editing-p))` is this Rolodex's rule for unsaved work: while a
card is open in the editor, New and Edit do not apply, so a draft can never
be pushed aside. `editing-p` comes in the next section. Quokka has no rule of
its own about unsaved work; another program might ask, or keep drafts, and
the platform leaves that to it.

`:confirm` asks before the command runs, with the text it is given. Deleting
is the one thing in the Rolodex you cannot take back by pressing Cancel.

## 7. The editor

The editor is a second viewer. It never changes a card while you type.
It edits a **draft**, a property list of the card's fields, and only *Save*
puts the draft into the store, in one journalled change. *Cancel* throws
the draft away, and the card is as it was.

```lisp
(define-viewer card-editor ()
  ((card :initarg :card :initform nil :reader edited-card)
   (draft :accessor draft))
  (:minimum-size 300 220))

(defmethod initialize-instance :after ((e card-editor) &key)
  (let ((card (edited-card e)))
    (setf (draft e)
          (if card
              (list :name (name card) :phone (phone card)
                    :email (email card) :notes (notes card))
              (list :name "" :phone "" :email "" :notes "")))))

(defmethod viewer-title ((e card-editor))
  (if (edited-card e)
      (format nil "Edit ~A" (name (edited-card e)))
      "New card"))

(defmethod display-viewer ((e card-editor) stream)
  (accepting-values (stream)
    (text-field stream (getf (draft e) :name)  :label "Name"  :type 'name-text
                :check (lambda (name) (name-free-p name (edited-card e))))
    (text-field stream (getf (draft e) :phone) :label "Phone" :type 'phone-number)
    (text-field stream (getf (draft e) :email) :label "Email" :type 'email-address)
    (text-field stream (getf (draft e) :notes) :label "Notes" :type 'paragraph)))

(defun editing-p ()
  "True while the editor slot holds a card being edited."
  (viewer-in-slot :detail))
```

The fields are the same `text-field` as the search bar, bound to places in
the draft; `getf` is a place, so `setf` can write into a property list.
`accepting-values` only lays them out as a form, one labelled field to a
row.

What a field accepts is its presentation type. A presentation type turns
the text you type into a value, and when the text cannot be one, it signals
a condition saying why:

```lisp
(define-presentation-type name-text () :inherit-from 'string)

(define-presentation-method parse-input ((type name-text) text)
  (let ((name (string-trim " " text)))
    (if (plusp (length name))
        name
        (error 'input-not-of-required-type :string text :type type
               :format-control "A card needs a name."))))

(define-presentation-type email-address () :inherit-from 'string)

(define-presentation-method parse-input ((type email-address) text)
  (if (or (string= text "") (find #\@ text))
      text
      (error 'input-not-of-required-type :string text :type type
             :format-control "An email address has an @ in it.")))

(define-presentation-type phone-number () :inherit-from 'string)

(define-presentation-method parse-input ((type phone-number) text)
  (if (every (lambda (c) (or (digit-char-p c) (find c " +-()"))) text)
      text
      (error 'input-not-of-required-type :string text :type type
             :format-control "A phone number is digits, spaces and + - ( ).")))
```

The field catches the condition and shows its report under itself as you
type, and its border turns red. The types are reusable: an `email-address`
field in any other program checks itself the same way. Parsing and checking
are one step on purpose: a `date` field would return a date, not a string
that looks like one.

A rule that belongs to this program and not to the type goes in `:check`,
a function of the parsed value that answers true, or a string saying what
is wrong. The Rolodex wants names to be unique, which only it can know:

```lisp
(defun name-free-p (name editing)
  (or (notany (lambda (card)
                (and (not (eq card editing)) (string-equal (name card) name)))
              (store-items *cards*))
      "There is already a card with that name."))
```

Editing Ada and leaving her name alone must not count as a clash, so
`name-free-p` skips the card being edited, and the editor's `:check` is a
small function that passes it along. The `display-viewer` you typed before
it answered with `WARNING: undefined function: NAME-FREE-P`, for the same
reason as `open-editor` did.

Save and Cancel are the editor's commands, in its own command bar:

```lisp
(define-command (save-card :applies-to card-editor
                                  :label "Save" :bar t :keys (#\Return)
                                  :when (viewer-fields-valid-p e))
    (e)
  (let ((card (edited-card e)))
    (if card
        (apply #'store-update *cards* card (draft e))
        (store-add *cards* (apply #'make-instance 'card (draft e)))))
  (close-viewer e))

(define-command (cancel-edit :applies-to card-editor
                                    :label "Cancel" :bar t :keys (#\Escape))
    (e)
  (close-viewer e))
```

`viewer-fields-valid-p` is a plain function the platform offers: true when
no field in the viewer is showing a complaint. Using it in Save's `:when` is
this program's choice; hovering over Save says which field is wrong. The
draft's keys are the card's initargs, which is why one `apply` serves both
a new card and a changed one, and `store-update` makes the change one
transaction.

## 8. A layout of its own

Where does the editor open? Not on top of the list, and not in some tile
Quokka picks: the Rolodex gets a layout of its own, with a slot for the list
and a slot for the editor.

```lisp
(define-layout rolodex-layout ()
  (:side-by-side (:slot :main :weight 3)
                 (:slot :detail :weight 2)))

(defun open-editor (card)
  (open-viewer 'card-editor :card card :slot :detail))
```

`:slot :detail` puts the editor in the slot of that name on the surface.
This is the last of the program, and `open-editor` is no longer undefined.
Now open the layout, and the list in its main slot:

```
ROLODEX> (open-layout 'rolodex-layout)
ROLODEX-LAYOUT
ROLODEX> (open-viewer 'card-list :slot :main)
#<CARD-LIST Rolodex>
```

The layout opens beside the tile that has the focus, the listener's. An
application usually wants a desktop of its own instead, and a system says
which viewer it starts with and which layout it uses in two lines of its
definition, which the browser lists under the package's *systems*:

```lisp
(define-system :rolodex
  (:packages :rolodex)
  (:main-view rolodex:card-list)
  (:layout rolodex:rolodex-layout))
```

This command then does what the two forms do, on a desktop named `rolodex`,
and asked again shows that desktop:

```
Start Application rolodex
```

The strip at the top of the screen names the desktops; click *Desktop 1* to
come back. The rest of the tutorial keeps the Rolodex beside the listener,
where you can watch both.

## 9. Using it

The list is on the left of the layout, with both cards, *New card* in its
command bar and *Edit* and *Delete* on each row. The slot on the right is
titled *Detail* and says *Nothing open*.

Type `mc` in the search bar and only John McCarthy is left. Click *Edit* on
his row and the editor opens on the right. While it is open, New card and
every Edit button do not apply.

![The list narrowed to John McCarthy, and his card open in the editor](../../book/src/mockups/png/12-rolodex-tutorial-2.png)

*Searching narrows the list as you type. With a card open, New card and Edit are drawn dashed.*

Type a phone number with a letter in it, and watch the field complain and
Save stop applying.

![The phone field outlined in red, with its complaint under it, and Save not applying](../../book/src/mockups/png/12-rolodex-tutorial-3.png)

*The field shows the report of the condition that parse-input signalled.*

Fix it, say to `650 723 2274`, and press Return: the card is saved, the
list shows the new number, and the slot is empty again. Click *New card*
above the list, or press `n`, and the editor opens empty; *Cancel*, or
Escape, closes it. Clear the search bar, click *Delete* on Ada's row, and
the Rolodex asks *Delete Ada Lovelace?*
over the list, with *Delete* and *Cancel*; the question is delete-card's
`:confirm`. Answer *Delete*, and she is gone.

Reload the page, or close the tab and open the world tomorrow, and the
Rolodex is there again beside the listener, with every card you added and
without the one you deleted.

## 10. Changing it while it runs

Add a birthday. First keep hold of a card, to see what happens to it:

```
ROLODEX> (defvar *john* (first (store-items *cards*)))
*JOHN*
```

Then define `card` again with one more slot, and give the editor's draft
and its form a line each for it:

```lisp
(defclass card (private-object)
  ((name  :initarg :name  :accessor name)
   (phone :initarg :phone :initform "" :accessor phone)
   (email :initarg :email :initform "" :accessor email)
   (notes :initarg :notes :initform "" :accessor notes)
   (birthday :initarg :birthday :initform "" :accessor birthday))
  (:metaclass stored-class))

(defmethod initialize-instance :after ((e card-editor) &key)
  (let ((card (edited-card e)))
    (setf (draft e)
          (if card
              (list :name (name card) :phone (phone card)
                    :email (email card) :notes (notes card)
                    :birthday (birthday card))
              (list :name "" :phone "" :email "" :notes "" :birthday "")))))

(defmethod display-viewer ((e card-editor) stream)
  (accepting-values (stream)
    (text-field stream (getf (draft e) :name)  :label "Name"  :type 'name-text
                :check (lambda (name) (name-free-p name (edited-card e))))
    (text-field stream (getf (draft e) :phone) :label "Phone" :type 'phone-number)
    (text-field stream (getf (draft e) :email) :label "Email" :type 'email-address)
    (text-field stream (getf (draft e) :birthday) :label "Birthday")
    (text-field stream (getf (draft e) :notes) :label "Notes" :type 'paragraph)))
```

Every card you already have is the same object as before, with a new slot;
CLOS updates an instance when its class changes, the first time the
instance is touched:

```
ROLODEX> (list (eq *john* (first (store-items *cards*))) (birthday *john*) (phone *john*))
(T "" "650 723 2274")
```

Click *Edit* on John's row, and the editor has a *Birthday* field between
Email and Notes. No card was lost, and nothing was restarted.

## 11. Keeping it, and giving it away

Commit when you are happy. This opens the history viewer, which lists what
changed:

```
History
```

and this commits it:

```
Commit Rolodex, first version
```

Rolling back to a commit later puts the Rolodex's definitions back and
leaves your cards alone, since they are data. A save point keeps the whole
world, the cards too:

```
Save Point Before the import
```

To give the Rolodex to someone, export it:

```
Export As Web Page rolodex
```

They get one file, `rolodex.html`, and open it in their browser. In it are
the list, the search bar, the editor and the buttons, and an empty
Rolodex. An export writes your program and not your data: `*cards*` goes as
its `defvar`, which makes a new store. A variable can be marked to go with
its value, with `(save-with-value *cards*)`, and even then this store would
arrive empty, because it is private. Your cards stay with you.
The cards they type into it are kept in their browser, because `*cards*` is a
journalled store, and if you send them a newer `rolodex.html`, their cards
are in that one too. Someone who has Quokka may want the program's text
instead, and this gives them that, as an archive of files:

```
Export System rolodex
```

## Try next

- *Undo* instead of asking before Delete. A store can undo its own last
  changes, one transaction at a time: `(store-undo *cards*)`. The store does not know about commands, so the
  Rolodex wires it up itself, with an *Undo* command in the list's bar
  (`:when (store-can-undo-p *cards*)`) and Delete without its `:confirm`.
- A package `rolodex.import` in the same system that reads vCard files,
  with a command *Import Cards* that takes a file.
- Highlight a card whose birthday is today, with an ink from the theme.
- Give a plug-in the store's reading half only, and show that it cannot
  change a card: a first exercise in object capabilities.
