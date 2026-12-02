# Drawing only what changed

> *Where this fits.* Chapter 108 described how a viewer is drawn again
> after every event: `display-viewer` draws the whole picture into fresh
> records, and *reconciliation* compares them with the records the page
> has, so that only what differs is sent. Chapter 118 made that comparison
> linear in the number of records. This chapter is about the cost that is
> left, which is drawing everything in the first place, and about the
> macro CLIM has for not doing it: `updating-output`. With it, a key at a
> list of a hundred rows costs an eighth of what it did.

*Status: done, issue #299, in phase 6. The target, an event at a list of a
hundred rows in under 50 ms, is met for a list that uses
`updating-output`; one that does not still draws every row.*

## Where the time went

Phase 6 set itself a speed target when the Rolodex became its gate: a key
at a list of a hundred rows, each a name, a phone number and a button,
should take under 50 milliseconds in the browser (#169). The step
benchmark of chapter 111 has such a list, `redisplay-100-button-rows`, and
after the fixes of chapter 118 it cost 4.8 million steps a key. The
browser runs about eighteen million steps a second, so 50 ms is about
0.9 million: we were more than five times over.

The profiler (chapter 111) said where the steps went. A quarter went to
reconciling, which is already linear. Three quarters went to drawing: a
hundred times `make-instance` for the row's records, `format` writing its
text, and, for every record made, a walk up the stack to find the function
that drew it (chapter 96). We could make each of those cheaper, and we
looked at that first. But all of it together was not five times, and every
row was still drawn on every key, although a key that moves a marker from
one row to the next changes two rows and leaves ninety-eight as they were.

## CLIM's answer

CLIM met the same problem in the early 1990s, on machines slower than a
browser, and its answer is in the specification as *incremental
redisplay*. The program wraps a piece of its output in `updating-output`,
names it with a `:unique-id`, and says what it depends on with a
`:cache-value`:

```lisp
(dotimes (row 100)
  (updating-output (stream :unique-id row :cache-value (eql row (marked v)))
    (present row 'integer :stream stream)
    (write-string (if (eql row (marked v)) " <" "  ") stream)
    (command-button stream 'bench-row)
    (terpri stream)))
```

The next time the viewer is drawn, each `updating-output` looks for the
piece it made last time under the same id. If it finds one and the new
cache value passes `:cache-test` (by default `eql`) against the old one,
it does not run its body: the old output is still right, so it is used
again. Here a row's cache value is whether it has the marker, which is
true for one row and false for the rest, so a move draws two rows.

The cache value is a promise the program makes, and Quokka cannot check
it. If a row showed the card's phone number and its cache value were only
the card's name, a changed phone number would not be shown. The same goes
for what the platform draws inside the piece: a button whose command
applies only some of the time, as the Rolodex's *Edit* does while a card is
being edited, is part of what the row shows, and its state has to be in
the cache value too.

## Putting the old record back

Quokka's redisplay builds a fresh tree of records and reconciles it with
the old one, and the fresh records stay: each takes the identity of the
old record it matched, the number the page knows it by (chapter 108). For
`updating-output` we wanted the opposite for a piece that did not change.
The old record should stay, and the page should hear nothing about it.

So when the cache value matches, `updating-output` puts the old record
itself into the fresh tree, where the body would have drawn:

```lisp
(defun %put-back-output (stream target old)
  (force-output stream)
  (vector-push-extend old (%record-children (stream-container target)))
  (setf (%stream-current target) nil
        (%stream-column target) (slot-value old 'column))
  (when %fields-drawn
    (dolist (field (reverse (slot-value old 'fields)))
      (push field (car %fields-drawn))))
  (push old (svref %output-scope 2))
  old)
```

It is put among the fresh container's children without being told it has
a new parent, so it is still the child of the old container it was in.
When reconciliation then looks among the old children for a match, it
finds the very record it is looking at. Two small changes to
`%reconcile-children` were all this needed: a record matched with itself
is not reconciled, and swapping it into its place does not clear its
parent, which until now always belonged to a record that was being thrown
away.

The rest of `%put-back-output` restores what drawing the body would have
done besides making records. A field drawn inside the piece is registered
with the viewer while it is drawn (chapter 121), so the record keeps the
fields drawn inside it and registers them again. And a record stream keeps
the column it has written up to, which `fresh-line` reads; the record
keeps the column its output ended in, so a `~&` after a row put back does
what it did after the row drawn.

## Finding last time's piece

The ids are looked for the way CLIM scopes them: among the pieces drawn
directly inside the same `updating-output`, or at the top of the viewer.
Each level keeps the list of pieces its last drawing made, in order. A
hash table from id to record looked like the obvious way to find one, and
would not have worked here. An object with identity, such as a card, hashes
in Quokka by its type alone, never by its address, because the collector
moves objects (chapter 59), so a hundred cards would all land in one
bucket. The search the reconciliation of chapter 118 already uses does
better: a drawing nearly always draws its pieces in the order it drew them
last time, so the search starts where the last piece was found, and each
piece is found at the first place it looks.

The page needs one new kind of node, `:output`, for the record a piece
draws into. It is a `span` with `display: contents`, which gives it no box
of its own. A table row inside one is laid out as the table's row, as if
the `span` were not there.

## What did it cost?

About a hundred lines of Lisp, in `ui-presentations.lisp`, and eight in
the page. With each row in `updating-output`, a key at the list of a
hundred rows with a button on each costs 583,000 steps, down from 4.8
million, which is under the 0.9 million that 50 ms buys. A list that does
not use `updating-output` pays a little more than before: each drawing
makes the vector that keeps its pieces, and reconciliation asks of each
child whether it is the old record itself, which together cost the
benchmark's plain lists about 7,000 steps in 4.8 million.

## What is still missing

We did not make drawing itself cheaper, so a list that does not use
`updating-output` is as slow as before, and a list whose rows all change
at once, as when a search narrows it, is drawn in full. The issue lists
the cheaper drawing we considered: finding a record's drawing function
once per frame of the stack instead of once per record, and reusing one
record stream per presentation (#299). CLIM's `:fixed-output`, `:all-new`,
`:parent-cache` and `:record-type` options are accepted and ignored, and
inside a picture `updating-output` only runs its body.
