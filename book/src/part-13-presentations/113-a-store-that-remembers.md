# A store that remembers

> *Where this fits.* Chapter 112 let a metaclass see every write to its
> instances' slots. This chapter builds the first thing that needs it: the
> core of the stores library, which keeps a collection of objects safe by
> writing every change to a journal as it is made. Chapter 114 puts the
> journal in the browser's storage, so that a reload brings everything back.

*Status: done, the second sub-step of step G of phase 5 (#209); the
transaction log, the checked replay and the redefinition of a stored class
came with step B of phase 6 (#212, #214, #216, #217, #218).*

## Commands, not mutations

A world saves itself by snapshots, taken from time to time. Between two
snapshots, the work done since the last one is at risk, and for data that
matters, a card added to a Rolodex a second before the tab crashed, a
snapshot every few seconds is not enough. Databases solve this with
*write-ahead logging*: before a change is made, a record of it is written to
a log, and after a crash the log is replayed. `docs/design.md` decided that
a world's data is journalled this way, and decided what goes in the journal:
not every write to every object, which would fill it with the noise of the
compiler's own tables, but the commands a program gave. *Add this card.
Change that card's email.* Prevayler named this pattern for Java in 2002,
and bknr.datastore is its Common Lisp form; ours follows bknr's.

A program asks for it by putting its objects in a journalled store:

```lisp
(defclass card (private-object)
  ((name  :initarg :name  :accessor name)
   (phone :initarg :phone :initform "" :accessor phone)
   (email :initarg :email :initform "" :accessor email))
  (:metaclass stored-class))

(defvar *cards* (make-store :private t :journalled t :name "*CARDS*"))
```

`store-add` journals the new card with every slot it has, and a change is
made in a transaction:

```lisp
(with-transaction (*cards*)
  (setf (email ada) "ada@example.org"))
```

A journalled store takes only instances of a `stored-class`, because those
are the only objects whose later changes it can see. Anything else is
refused when it is added.

## The transaction's log

The `setf` inside the transaction is an ordinary one. It reaches
`stored-class`'s method of `(setf slot-value-using-class)`, the slot
protocol of chapter 112, which writes a line in the transaction's *log*.
`slot-makunbound` reaches the same method's twin, since making a slot
unbound is a change too. The log holds three kinds of line, newest first:

```lisp
(:add object number)               ; put in the store
(:remove object number position)   ; taken out, from this place in it
(:slot object name old)            ; a slot first changed; OLD it held before
```

A slot gets a line only the first time the transaction changes it, so a
loop that writes one slot a thousand times leaves one line, holding the
slot's oldest value. Everything else the store needs follows from that one
log, read in one direction or the other.

When the transaction ends normally, the log is read oldest first and becomes
one journal entry. An `:add` is written with every slot the object has at
that moment, and a slot's line with the value the slot has at that moment,
so the journal holds each slot once with its last value.

When the transaction does not end normally (an error, a `throw`), the log is
read newest first and undone: an added object is taken out, a removed one is
put back at the place it came from, and each changed slot gets its oldest
value back. The undo writes a slot by the standard method's worker, not by
`setf`, so it goes past the store's own method and any method a program has
added to the protocol. Putting back a value is not a change a program asked
for, and nothing should journal it or count it.

A transaction is open while its body runs and *undoing* while it is undone,
and the store forgets it only once the undo has finished. If the undo is cut
short anyway, by the step budget or by Stop, the store still holds the
half-undone transaction, and every later transaction or write on it is an
error that says the store is damaged and that opening the world again gives
the store as its journal has it.

A write outside a transaction, to an object in a journalled store, is the
mistake everyone makes on the first day. It is an error with two restarts,
as bknr.datastore makes it: *Make this change through the store*, which
turns it into a transaction of its own, and *Change it anyway,
unjournalled*. The rule is the library's, not the platform's: another kind
of store could have other rules, and the platform would not know.

## When the class changes

The Rolodex tutorial adds a `birthday` slot to `card` while the program
runs, and every card already in the store gets it. CLOS does this lazily
(CLHS 4.3.6): the first time a card's slot is touched after the
redefinition, the card is brought up to date, and its new slot is given its
initform, by a write. That write is not the program's. It happens again in
any world where the same class meets the same object, so there is nothing to
journal, and it must not be refused for being outside a transaction.

So CLOS says, while it brings an instance up to date, which instance that is
(`%updating-instance`), and the store's method lets that object's writes
through unjournalled. Replay does the matching thing from the other side. An
`:add` names every slot the object had, an unbound one as `(slot)` with no
value, so a slot that the entry does not name at all is one the class has
gained since, and replay gives it its initform.

## The journal's entries

An entry is text, the printed form of a list:

```
(:TRANSACTION 1 (:SET 1 ROLODEX::EMAIL "ada@example.org"))
```

The store is named by its number in the world, and each object by its
number in its store, so that replay after a snapshot finds them: a snapshot
holds the store and its objects with their numbers, and the entries written
since it name them. The changes are `:add`, `:remove`, `:set` and `:unset`,
in the order the transaction made them. A value is anything that prints
readably, or another stored object, written as its two numbers,
`(:stored 1 2)`. Anything else cannot be journalled, and saying so is an
error, which undoes the transaction.

Replay applies an entry whole or not at all. The journal comes from the
host's storage, so replay trusts none of it: it first checks the entry from
end to end (every class a stored class, every object it names there or added
by the entry, every slot one its object has, every stored object a value
refers to one that will exist), and only then changes anything. It applies
the entry in two passes. The first makes and numbers every object the entry
adds, and the second fills their slots and makes the other changes. Two
cards added together, each the other's friend, need this: when the first
card's `friend` slot is filled, the second card already exists.

## The first version, and what the review found

The first store kept two lists in a transaction, its writes and the objects
added and removed, and undid writes one at a time through `setf`. The review
after phase 5 (#211) found six ways that broke "all of a change or none of
it", and each one taught something.

1. Two lists lost the order between them. A card added and removed in one
   transaction was journalled as an `:add` whose number had already been
   forgotten, `(:ADD NIL CARD ...)`, which replay could not apply. Undone, it
   stayed in the store, because the undo forgot the added objects first and
   then put the removed ones back. And a removal undone put the card back at
   the front of the store instead of where it had been (#216). One log, read
   in either direction, has the order by construction.
2. `slot-makunbound` went unseen, since the store had a method only on the
   writing function. There was also no `:unset` change to journal it with
   (#216).
3. An undo of a thousand writes made a thousand writes back through the
   store's method, about 1,200 steps each. A budget of five million steps
   ran out in the middle, and the world was left with a card whose number no
   journal entry described, and with a store that looked clean (#217).
   Logging only the first write of a slot made the undo short, and keeping
   the transaction until the undo ends made a cut-short undo visible.
4. Replay made each object as it came to it, so a reference to an object
   added later in the same entry found nothing and quietly became `nil`
   (#214). The two passes fixed it, and a reference that still cannot be
   found is now an error.
5. Replay applied an entry change by change. When the second `:add` named a
   class that no longer existed, the first stayed and the rest was lost.
   `store-add` took anything, a number included, which replay could not
   make again (#218). The check before applying, and the refusal in
   `store-add`, close both.
6. Adding a slot to `card` made the first read of every old card an error,
   `changed-outside-transaction`, because the initform written by the
   update looked like a program's write (#212). The tutorial's section 10,
   the step the next phase's gate depends on, failed at the first redraw.

## What did it cost?

No Rust. `lisp/library/stores.lisp`, a package, `QUOKKA-STORES`, and one
variable in `clos.lisp`. The tests in `differential.rs` are each a fault
from the review, reproduced before it was fixed: a store that writes ahead
and replays, a class that gains a slot, two cards that refer to each other,
a transaction that adds and removes and unbinds, an undo that a program's
method does not see and that says when it was cut short, and entries that
are refused whole. A store is named in messages by the `:name` it is given;
finding the variable that holds it would need the package iterator, which
the library defines only in its last file.

Some things are still missing. `change-class` of a stored object has no
change in the journal yet, so its transaction cannot be replayed (#300). Undo, which
a journalled store could offer from the old values its log keeps, is not
built either.
