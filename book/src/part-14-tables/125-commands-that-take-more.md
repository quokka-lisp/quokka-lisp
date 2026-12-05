# Commands that take more

> *Where this fits.* Chapter 112 gave Quokka commands: a function with a
> name, bound to a button, a key, a menu entry and the command line, which
> runs on one thing, a viewer or the object of a presentation. The Rolodex
> needs commands that run on two, *Edit* on the list and the card you
> chose, and one that asks before it deletes. This chapter extends commands
> to more arguments, adds the question, and lets a presentation type say
> how its objects are drawn.

*Status: done, step E of phase 6 (#303).*

## A command on a viewer and an object

The Rolodex's list of cards has an *Edit* command, which opens the
editor on a card, and it needs both: the list, whose editor it opens, and
the card. A command's first parameter is what it applies to, and now any
further parameter, written `(name type)` as CLIM writes it, is an object of
that presentation type:

```lisp
(define-command (edit-card :applies-to card-list :label "Edit"
                           :when (not (editing-p v)))
    (v (card 'card))
  (open-editor v card))
```

Until this step a command like this was refused everywhere a person could
ask for it, since there was nowhere for the card to come from. There are
three places now, and each is the place the person already is when they
want it.

A button in a row passes its row's object. We gave `command-button` the
shape of a call of the command, the stream first and then the arguments
after the viewer:

```lisp
(command-button stream 'edit-card card)
(command-button stream '(edit-card :label "Open") card)
```

The other shape we considered was keywords, `:arguments (list card)`,
which cannot be misread but makes the common case longer and does not
look like what pressing the button does. The label, when it differs from
the command's own, goes with the name, the way `define-command` puts its
options with the name. The keyword `:object` the old `command-button` took
is gone; no program used it.

A right press on a card opens its menu (chapter 112), which now lists the
commands of a viewer whose second parameter takes a card, beside the
commands defined on cards themselves. They run on the viewer the card is
in. A card shown somewhere else, say in the listener after `(first
*cards*)`, is offered the commands of the viewer of that class that last
had the focus, or the first one on the screen. This is CLIM's
*presentation-to-command translator*, the rule that turns pressing on an
object into a command with that object as an argument, with CLIM's
command tables replaced by the viewers that are open.

At the command line, typing `Edit Card` with the list focused gives the
list as the first argument, as before, and then asks for the rest in
turn: *Edit Card: click a card.* The next press on a presentation of the
right type supplies it, and the command runs once it has them all. Its
`:when` is asked only then, since it may name any parameter; before then,
the parameters not yet known are nil.

When this chapter was written every argument after the first was clicked.
Chapter 136 let the command line take typed text too: an argument whose
type is a string, or has a `parse-input` method, is asked for as *type a
name* and may follow the command's name on the same line.

## Asking first

*Delete* should ask. In most toolkits a command that asks calls a
function that shows a dialog and returns the answer, and the command goes
on from there. That function waits, and nothing in Quokka may wait: the
machine hands control back to the browser after each slice (rule 4), and a
command stopped halfway through, inside a dialog, would be a process
parked in the middle of a command, which the world would have to save and
bring back.

So `:confirm` is an option of the command, a form like `:when`'s whose
value is the question:

```lisp
(define-command (delete-card :applies-to card-list :label "Delete"
                             :confirm (format nil "Delete ~A?" (name card)))
    (v (card 'card))
  (store-remove *cards* card))
```

Asked to run, the command does not run. The world shows a **dialog**
over the viewer's tile: the question, a button with the command's label
and a *Cancel* button. Pressing the first runs the command, if it still
applies; anything else closes the dialog. The question is a record like
any other (chapter 96), of a new kind, `:dialog`, which the page draws
over the tile with the role a screen reader knows as an *alert dialog*.
The first button has the focus, so Enter answers yes, which is what the
browser does with a focused button, and Escape presses Cancel. Because
the question is asked before the command runs and not inside it, the
command's body is exactly what it would be without the question.

## How a card is drawn

`present` writes an object as a presentation of its type. Until now it
wrote it as `prin1` would, which for a card is `#<CARD {4F21}>`. A
presentation type can now say how its objects are drawn, with the same
`define-presentation-method` that `parse-input` uses (chapter 124):

```lisp
(define-presentation-method present (object (type card) stream view)
  (write-string (name object) stream))
```

CLIM passes a *view* as well, which says whether the object is drawn in
a dialog, in a menu or in text. Quokka has one view, so a method is given
nil, and accepts the parameter so that it reads as CLIM's.

## Keys written as characters

The Rolodex binds its commands to keys written as characters,
`:keys (#\n)` for *New card* and `(#\Return)` for Save, and a key was a
keyword until now (`:n`, `:enter`), a character failing with a type
error. A character is now the key that types it, as CLIM's gestures allow:
`#\n` is the key labelled n, and the characters with names, `#\Return`,
`#\Newline`, `#\Escape`, `#\Tab`, `#\Space`, `#\Backspace` and
`#\Rubout`, are the keys of those names.

A key that is none of these is refused when the command is defined, with a
message that says what a key is: a keyword, a character, or a list of the
modifiers `:control`, `:alt`, `:shift` and `:meta` ending in one of those
(`%check-command-keys`). Before the review after phase 5 (#243), a string
such as `"n"` got through the definition and failed later, as "The value
"n" is not of type SYMBOL" from the function that names keys for the page,
which says nothing about where the mistake was. The page spells a key held
with modifiers in one order, `Control+Alt+Shift+Meta+`, and the world
builds that prefix in one function, `%modifier-prefix`, which a line of
`smoke-wasm.mjs` holds to the page's own `keyName` for all sixteen sets of
modifiers.

## What did it cost?

No Rust. In `ui-commands.lisp`, a command keeps a `:confirm` function, its
`:when` and `:confirm` are functions of every argument, and asking whether
a command applies, running it and drawing its button pass the arguments
on. `command-button` took its new shape, the menu became a list of
complete calls, the command line keeps the arguments it has been given,
and the dialog is a record class of its own. `present` looks for a
method. The page draws the dialog and sends Escape as a press on its last
button. The tests greet a person from a row's button, from the person's
menu and from the command line, clear a log with a key written as a
character, and cancel and confirm *Forget*.
