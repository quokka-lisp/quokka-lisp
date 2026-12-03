# Tables

> *Where this fits.* Chapter 96 made output into records, a tree that the
> world owns and the page draws, and chapter 112 made some of those records
> presentations that remember the object they show. So far records could
> stack downwards or stand side by side, which is enough for a listener and
> a picture but not for a list of cards whose phone numbers should line up.
> This chapter adds tables, in the form CLIM gave them, and settles a
> question every later layout in this part meets again: whether the world
> or the page decides where things go.

*Status: done, step C of phase 6 (#301).*

## A list that lines up

The Rolodex of phase 6's tutorial shows its cards as a list, one row a
card, with the name, the phone number and two buttons:

```lisp
(formatting-table (stream)
  (dolist (card cards)
    (formatting-row (stream)
      (formatting-cell (stream) (present card 'card :stream stream))
      (formatting-cell (stream) (princ (phone card) stream))
      (formatting-cell (stream)
        (command-button stream 'edit-card card)
        (command-button stream 'delete-card card)))))
```

Written with `format` and spaces, the phone numbers would start wherever
each name ended, since a proportional font gives `Ada Lovelace` and `John
McCarthy` different widths whatever their number of letters. The three
macros are CLIM's (CLIM II, chapter 17), and they say only what belongs
together: what is written inside `formatting-cell` is one cell, the cells
of a `formatting-row` are one row, and the rows of a `formatting-table`
line up in columns. Nobody says how wide a column is.

## Who measures

Someone has to work out the widths. In CLIM it is the Lisp side: each cell
is drawn into an output record whose size the system knows, because CLIM
draws its own text and knows its fonts, and the table places every cell
once all are measured. We could not copy that, because the world does not
know how wide its text is. It never sees a font. The page draws all text
with the browser's fonts, at whatever size the person chose, and the world
only says what text there is (chapter 96, decision 3 of `docs/display.md`).

We wrote down three ways to go (#301). The world could measure, by asking
the host for the width of every cell's text, one request a cell, or by
keeping a table of character widths for every text style the theme uses;
and it would measure again at every redisplay. The page and the world could
share the work, the page measuring and sending the widths back as an
event, and the world placing the cells: two round trips for every table,
for a result the person cannot tell from the third way. Or the page could
do all of it. The browser already has a layout algorithm for exactly this,
the HTML table, which sizes each column to the widest thing in it.

We chose the page. The world makes a table record holding row records,
each holding cell records, and each cell is an ordinary container for
whatever its body wrote: text, presentations, buttons, even another table.
The page draws them as `<table>`, `<tr>` and `<td>` elements and lets the
browser size the columns. This follows from a decision already taken in
phase 4, that the world says what is shown and the page lays it out, and
it costs nothing new: a redisplay compares a table as it compares any
container, cell by cell, so a changed phone number is sent as a new text
for one cell and nothing else.

The options CLIM gives for spacing and minimum sizes become properties of
the records, and since a property is a name or a number and never CSS, the
sizes are numbers of logical pixels:

```lisp
(formatting-table (stream :x-spacing 12)
  ...
  (formatting-cell (stream :align-x :right) (princ (phone card) stream)))
```

The page turns `:x-spacing` and `:y-spacing` into the padding between
cells, `:align-x` and `:align-y` into the cell's alignment, and
`:equalize-column-widths` into a measurement after each change that gives
every column the width of the widest cell, which is the one thing a
browser's table will not do by itself. Two of CLIM's options,
`:multiple-columns`, which folds a long table into several side by side,
and `:record-type`, which lets a program supply its own record class, are
refused with an error that names them. Nothing in phase 6 needs them, and a
program written for CLIM that uses one should say what it is missing rather
than draw something else.

## Text outside a cell

A table's body is a program, and it can write anything to its stream, in
any place. What should happen to text written inside `formatting-table` but
outside every row, or inside a row but outside every cell? CLIM II does not
say. A table has no place for it: it is neither a row nor a cell, and the
page has no element to draw it in.

We made it an error. Each macro binds its stream variable to a new stream
for its part of the table, and the stream a table's or a row's body writes
to refuses text:

```lisp
(defmethod stream-write-string ((stream %table-part-stream) string &optional start end)
  (declare (ignore string start end))
  (%outside-cell stream))
```

The message says where the text belongs, `Output inside formatting-table
belongs in a formatting-cell.`, and since a viewer's error is shown in the
viewer (chapter 96), a misplaced `format` shows up as that sentence in the
tile instead of as text drawn somewhere odd. A presentation, a drawing or a
button put straight into a table or a row is refused the same way. The
stream is a record stream all the same, so that `with-text-style` around a
row reaches its cells, which take their style from the stream they were
made from.

## Built where the body runs

A table typed at the listener is built in the listener form's own thread,
like a presentation or a drawing, and the rule of chapter 96 holds for it:
records on the page belong to the command loop. So `formatting-table`
builds the whole table detached from the page, through streams of its own,
and when the body has finished it asks the command loop to attach it, after
whatever the form wrote before. The cells inside are filled while the
table is still detached, so nothing on the page changes until the table
appears whole.

## A table without a page

Not every stream keeps records. A table written to a string stream, or to
the console of a world run from a terminal, has no page to lay it out. We
first thought to refuse it there, as a button is refused. But the macros
are useful for plain text too, and the console is where a program is
tested before it has a viewer, so on such a stream each cell is written to
a string, and the table is printed with each column padded to its widest
cell and a space between columns:

```
Ada   20
John 650
```

Here the characters of a fixed-width console are the measurement that the
world lacks on the page, and `:align-x` is honoured by padding on the left.
Pixel sizes mean nothing in a console and are ignored there.

## What did it cost?

No Rust, and nothing changed in redisplay. A new library file,
`ui-tables.lisp`, holds the three record classes, the stream that refuses
text, the three macros and the plain-text table. The page has three new
kinds of element, a few lines of CSS for the spacing, and the measurement
for equal columns. The tests in `crates/quokka-wasm` draw a table in a
viewer and find it sent as rows of cells, a changed number sent as that
cell's text alone, and a stray `write-string` reported in the viewer; they
type a table at the listener and find it sent whole, with a presentation in
a cell; and they write one to a string. CLIM's `formatting-column` and
`formatting-item-list` are not built, since the Rolodex needs neither.
