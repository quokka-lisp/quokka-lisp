# A store that remembers

> *Where this fits.* Chapter 112 let a metaclass see every write to its
> instances' slots. This chapter builds the first thing that needs it: the
> core of the stores library, which keeps a collection of objects safe by
> writing every change to a journal as it is made. Chapter 114 puts the
> journal in the browser's storage, so that a reload brings everything back.

*Status: done, the second sub-step of step G of phase 5 (#209).*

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

## Seeing the writes

The `setf` inside is an ordinary one. It reaches `stored-class`'s method of
`(setf slot-value-using-class)`, the slot protocol of chapter 112, which
notes the object, the slot, the value it had and the value it gets. When the
transaction ends, its changes become one journal entry, each slot written
once with its last value. If the transaction does not end normally (an
error, a `throw`), the method's notes are used the other way: every slot
gets back the value it had, and objects added are taken out again, so the
store has all of a change or none of it. We first wrote the transaction to
journal only, and noticed that a transaction cut short by an error left its
`setf`s in place while the journal never heard of them; after a crash the
world would open with a different card than the one on the screen.

A write outside a transaction, to an object in a journalled store, is the
mistake everyone makes on the first day. It is an error with two restarts,
as bknr.datastore makes it: *Make this change through the store*, which
turns it into a transaction of its own, and *Change it anyway,
unjournalled*. The rule is the library's, not the platform's: another kind
of store could have other rules, and the platform would not know.

## The journal's entries

An entry is text, the printed form of a list:

```
(:TRANSACTION 1 (:SET 1 ROLODEX::EMAIL "ada@example.org"))
```

The store is named by its number in the world, and each object by its
number in its store, so that replay after a snapshot finds them: a snapshot
holds the store and its objects with their numbers, and the entries written
since it name them. A value is anything that prints readably, or another
stored object, written as its two numbers. Anything else cannot be
journalled, and saying so is an error before anything changes. Replaying
reads the entries back and makes each change again, with the writes not
journalled a second time.

## What did it cost?

No Rust. `lisp/library/stores.lisp` and a package, `QUOKKA-STORES`. Until
the next chapter gives the host a journal, the entries go to a list in the
world, which is where the test reads them: it adds two cards, changes them
in every way the library allows, empties the store, replays the journal
and gets the same two cards. A store is named in messages by the `:name` it
is given; finding the variable that holds it would need the package
iterator, which the library defines only in its last file. Undo, which a
journalled store can offer from the old values it notes, is not built yet.
