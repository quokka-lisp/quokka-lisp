# Which record survives

> *Where this fits.* Chapter 96 built output records and redisplay by
> reconciliation: a viewer draws itself again into fresh records, and the
> fresh tree is compared with the one on the page, so that only what
> changed is sent. This chapter changes which of two matching records is
> kept, which the presentations of the next chapters depend on.

*Status: done, issue #157, the start of step E of phase 5.*

## Two records for one thing on the screen

When a viewer redraws, every record in its fresh drawing is new, and most
of them stand for something already on the page: the same line of text in
the same place, perhaps with a different number in it. Reconciliation
pairs them up, a fresh record with an old one of the same kind in the same
place, or with the same key. The page knows records only by their numbers,
so one of each pair has to give up its number, and the question is which
record is kept.

Phase 4 kept the old one. It stayed in the tree with its number, and took
the fresh one's properties, text and children; the fresh record was thrown
away. That copied what the page shows, and nothing else. A record class
with a slot of its own kept the slot's value from the first drawing, the
function that drew the record (`record-drawn-by`, chapter 96) included, and
a pointer that `display-viewer` had kept to the record it made pointed at
the thrown-away one. Neither mattered while records held only text. A
presentation, which the next chapters build, is a record that also holds
the object it shows and its type, and a click on it must find the object of
the latest drawing.

There were two ways to mend it. A generic function, `reconcile-record`,
could copy a subclass's slots into the old record, each subclass adding a
method for its own: the smaller change, and one that every new kind of
record would have to remember. Or the fresh record could be kept, and take
the old one's number. We chose the second. Every slot is then as last
drawn, with nothing to remember, and a pointer to a record made in
`display-viewer` stays good.

## What moves with the number

The old record knew some things the fresh one does not, all of them about
the page: that it is shown; where it sits among its parent's children; how
much of its text the page already has, so that more text can be sent as an
append (chapter 101); an editor's caret, where the person left it; the table
by which an event finds the record its number names; whether it has the
focus; and any note of a change already queued for the next message. All of
that moves to the fresh record, in one function, `%take-identity`. What the
page must be told is still worked out by comparing the old record with the
fresh one, before the old one is dropped: a property that differs, text
that differs, an editor whose text the program changed.

Children needed the most care. The fresh container begins with its own
fresh children, while the page has the old one's. So it is given the old
children first, quietly, since that is what the page has; each fresh child
that matches an old one then takes that one's number and its place; old
children that nothing matched are removed, and new ones inserted, each
change queued as a message, as before.

Two faults the review had found nearby went with it. An error in
`display-viewer` while the surface was first shown was outside every
handler, so the environment failed, started again, failed again, and was
stopped after three tries; that redisplay now runs as a command does, and
the error is shown in the viewer. And replacing a record that was not yet
on the page rewrote every queued note that named it, including a note
adding a child into it, so the child moved into the new record; now only
the note that would have shown it is rewritten.

## What did it cost?

No Rust, and about sixty lines of Lisp. The test is a viewer that keeps a
pointer to the record it drew and asks, at the next drawing, whether the
page's number finds that record. With the old record kept, the answer was
no from the second redisplay on.
