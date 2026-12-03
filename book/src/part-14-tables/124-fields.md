# Fields

> *Where this fits.* Chapter 99 gave the browser an editor for Lisp forms,
> and chapter 122 let a viewer handle any event by a method. A program of
> forms, such as the Rolodex of phase 6's tutorial, needs something
> smaller and more common: a box to type a name or a phone number into,
> which checks what you type and keeps it in the program's data. This
> chapter builds that field, the checking that comes with it, and a form of
> fields, and on the way meets the problem every form has, of where text
> lives while it is not yet right.

*Status: done, step D of phase 6 (#302).*

## A field is bound to a place

The Rolodex has a search bar above its list and an editor of four fields:

```lisp
(text-field stream (search-text v) :placeholder "Search names")

(accepting-values (stream)
  (text-field stream (getf (draft e) :name)  :label "Name"  :type 'name-text
              :check #'name-free-p)
  (text-field stream (getf (draft e) :phone) :label "Phone" :type 'phone-number))
```

The second argument of `text-field` is a **place**, anything `setf` can
write to, and the field shows what the place holds and writes what you
type back into it. `(search-text v)` is a slot of the viewer, and `(getf
(draft e) :phone)` is an entry in a property list, the draft of a card
being edited. A place is the idea chapter 43 built `setf` on: the
compiler asks `get-setf-expansion` how to read the place and how to write
it, and gets back a few temporary variables, the forms to read and write
through them, and the variable that holds the new value. `text-field` is a
macro that does the same and turns the two forms into two functions, one
that reads the place and one that writes it, which the field keeps:

```lisp
(defmacro text-field (stream place &rest options &environment env)
  (multiple-value-bind (temps values stores writer reader) (get-setf-expansion place env)
    `(let* ,(mapcar #'list temps values)
       (%text-field ,stream ',place (list ,@temps)
                    (lambda () ,reader)
                    (lambda ,stores ,writer)
                    ,@options))))
```

Typing in the field runs one command that the platform provides, *edit
field*, which writes the place. It runs as every command runs (chapter
110), so every viewer on the screen is drawn again after it, and the list
under the search bar shrinks as you type, though the Rolodex wrote no code
for that.

We chose this over CLIM's way. In CLIM a program asks for a value with
`accept`, which waits until the person has typed one, and a form is a
loop of `accept`s inside `accepting-values`. Nothing in Quokka may wait
(rule 4 of the design: the machine gives control back to the browser after
every slice), and a form half filled in would be a process stopped inside
`accept`, which is much harder to save with the world, or to look at in the
inspector, than a draft in a slot. So a field never waits: it writes, and
`accepting-values` only lays fields out.

## Checking what is typed

What a field accepts is its **presentation type**, the type chapter 112
gave every presentation. A type gets a method, `parse-input`, that turns
the text into a value, and signals a condition when it cannot:

```lisp
(define-presentation-method parse-input ((type phone-number) text)
  (if (every (lambda (c) (or (digit-char-p c) (find c " +-()"))) text)
      text
      (error 'input-not-of-required-type :string text :type type
             :format-control "A phone number is digits, spaces and + - ( ).")))
```

`input-not-of-required-type` is CLIM's condition, a kind of `parse-error`.
Parsing and checking are one step, so a `date` field would hand the
program a date, not a string that looks like one. A type with no method
of its own uses its supertype's: the presentation types form a lattice
(chapter 112), and a class's name is a type whose supertypes are its
superclasses. With none at all, a string type takes the text as it is,
and any other Lisp type reads the text as Lisp and checks the value with
`typep`, so `:type 'integer` works without a method.

A presentation type is not a class, so CLOS cannot choose the method.
`define-presentation-method` keeps a function under the name of the
generic function and of the type, and a call walks the type's supertypes
until it finds one, which is the search CLOS makes along a class's
precedence list, done by hand.

A rule of one program rather than of a type, such as the Rolodex's rule
that two cards may not have the same name, is given to the field with
`:check`, a function of the value that answers true to accept it or a
string saying what is wrong.

## Where the text lives until it is right

The first version of the field was the obvious one: show what the place
holds, and write what is typed. It fails as soon as the typing is not
yet a value. Type `020 79x` into the phone field. The text does not parse,
so nothing is written, the place still holds `020 7946`, and the redisplay
that follows the keystroke draws the field from the place, putting the old
number back under your fingers. A type that tidies what it is given fails
the same way while the text is good: the Rolodex's `name-text` trims
spaces, so typing `Ada ` writes `Ada`, and the space vanishes as you type
it, so that you can never type `Ada Lovelace`.

So a field keeps the text that was typed, apart from the place. Each
viewer holds a **field state** for every field it drew: the text shown,
the complaint if the text was not accepted, and the value the place held
when the text was set. When the field is drawn again, it shows its own
text as long as the place still holds that value, and otherwise the place
was changed by something else (another card opened in the editor, say),
and the field shows the place and forgets what was typed:

```lisp
(field (if (and old (equal (%field-place-value old) value))
           old
           (%make-field key (%value-text value) value)))
```

That needs a way to know which field is which from one drawing to the
next, since a drawing makes all its records afresh. We considered naming
each field by its label, which is what CLIM's `accepting-values` does
with its *query identifier*, but two fields with one label, or a column of
phone fields in a list, would share one state. A field is known instead by
its place: the place's form and the objects its subforms evaluated to.
`(phone card)` in a hundred rows is a hundred fields, one for each card,
and `(getf (draft e) :name)` is one. A program that wants to name a field
itself gives it an `:id`. A state is dropped when its field is not drawn
again.

The complaint is the report of the condition, shown under the field, and
the field's border turns red. The page marks the field invalid for a
screen reader and says the complaint is what describes it.

## Save, and why it does not apply

The platform offers `viewer-fields-valid-p`, true when no field in a
viewer is showing a complaint. Whether a command uses it is the program's
choice; the Rolodex's Save does, in its `:when`, so Save does not apply
while a field is wrong. A button that does not apply now says why when the
pointer rests on it, in the sentence the command line already said for a
command typed there, and when the reason is a field, that sentence names
it:

```
Save Card does not apply now: Phone: A phone number is digits, spaces and + - ( ).
```

`viewer-fields-valid-p` leaves the first complaint where the command's
button finds it. Any other `:when` function can leave a reason the same
way, and one that leaves none is reported as the form that was false.

## Keys in a field

A field is one line unless its type is `paragraph`. In a one-line field,
Enter inserts nothing, and Enter and Escape go on to the tile's commands,
where a form's Save and Cancel are bound to them. Printing keys never do,
so typing `n` in the search bar types an n and does not run the list's
*New card*, which is on `n`. When a viewer with fields is given the focus,
the focus goes to its first field (`viewer-focus-record`), so a form that
opens can be typed into at once. The environment does the same when it starts on a
surface of its own, so the first field of a form that is the whole screen
has the caret before anything is pressed, and on any other surface the
first tile has the keys.

## A form of fields

`accepting-values` lays its fields out as a table (chapter 123), one row a
field, its label in the first column and the field in the second, so the
labels and the fields line up whatever the labels' lengths. Since it is a
table, output inside it outside a field is the error chapter 123 described.
CLIM's options for `accepting-values` say how its waiting ends (an *OK*
button, a window of its own) and have nothing to do here, so they are
refused.

## What did it cost?

No Rust. In Lisp, `ui-fields.lisp` holds the condition, `parse-input`
with its default, the field states, `text-field`, `accepting-values` and
`viewer-fields-valid-p`; `ui-presentations.lisp` gained
`define-presentation-method`, which step E's `present` uses too; and a
viewer gained a slot for its fields. A command's state, whether it
applies and why not, is worked out in one function that the frame, the
buttons and the command line share.

That function cost more than it should have the first time. A tile's
frame decides whether to draw its buttons again by comparing a short list,
its title and each bar command's state, with the list it drew from
(chapter 112), and it builds that list at every redisplay. We put the
sentence saying why in the list, and the step benchmark (chapter 114)
measured a frame's redisplay at 81,686 steps where it had been 5,184:
every redisplay formatted two sentences for every command that did not
apply, to find out that they had not changed. The list now holds the
reason a `:when` left, a string already made or nil, and the sentence is
built only when a button is drawn. The frame costs 5,653 steps, the rest
being the binding of `%unmet-reason` around each command's `:when`. The page shows a field's hint, keeps it
to one line, draws it red when it complains and passes Enter and Escape on.
The tests type a valid and an invalid phone number, find the place written
and then left alone, the complaint under the field, Save's reason, and the
typing replaced when the place is changed from elsewhere, and lay a form
out as a table.

The test found a bug older than fields. A field finds its state through
the viewer being drawn, `%drawing-viewer`, a special variable that
`%draw-contents` binds while the viewer draws. Its `defvar` stood below
that function in `ui-viewers.lisp`, and a variable is special only from
its proclamation on (chapter 35), so the compiler took the binding in
`%draw-contents` for an ordinary lexical one and the field saw the global
value, nil. The first keystroke worked, since writing the place needs no
old state, and the second, which does, lost what was typed. The same
mistake had left `command-button`'s default object nil since phase 5,
unnoticed because every program so far passed one. The `defvar` now
stands above the function.
