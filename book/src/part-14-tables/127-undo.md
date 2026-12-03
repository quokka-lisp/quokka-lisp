# Undo

> *Where this fits.* Chapter 116 built stores: objects whose changes are
> made in transactions, journalled so that a reload gives them back, with
> a log that takes a transaction back when it fails half way. The Rolodex
> wants an *Undo* command that takes back the last change a person made,
> after it succeeded, and after the tab was closed and opened again. This
> chapter keeps the logs, reverses them on request, and shows why the
> journal did not have to change to make an undo survive a reload.

*Status: done, step G of phase 6 (#305).*

## Undoing a store's last change

A store answers `store-undo` by reversing its newest transaction, and
`store-can-undo-p` says whether there is one to reverse:

```lisp
(store-update *cards* (first (store-items *cards*)) :name "Ada")
(names)                 ; => ("Ada" "B")
(store-undo *cards*)
(names)                 ; => ("A" "B")
```

That is from the tests in `differential.rs`, where `names` lists the cards'
names. The store knows nothing of commands, so a program that wants an
*Undo* button writes a command that calls `store-undo`, with `:when
(store-can-undo-p *cards*)`, so that the button applies only when there is
something to undo.

A transaction is the unit, so a transaction that changed three slots and
added a card is taken back whole, in one step. An undo is not itself put on
the list of things to undo, so a second `store-undo` goes on to the change
before, as most programs' *Undo* does. There is no redo.

Most of the work was there already. A transaction keeps a log of what it
did, newest first: each object it added, each one it removed with the place
it was taken from, and the old value of each slot the first time it changed
it (chapter 116). When the transaction fails, the store walks that log and
puts everything back. Undo is the same walk made later, so we kept the log
when the transaction ends normally instead of dropping it. The function
that undid a failed transaction became `%undo-log`, which takes a store and
a log, and both callers use it.

A store keeps the logs of its last 100 transactions, and `(make-store
:undo-limit 10)` sets another number. Without a limit a world would keep
every change it ever made, and each log holds on to the old values in it,
so the collector could never free them. A limit of 0 keeps none, for a
store whose changes are never undone.

## Stores that are not journalled

A store made without `:journalled` writes nothing to a journal, and until
this step it did not open transactions either: `store-add` simply put the
object in. A program that keeps some objects only while it runs should
still be able to offer *Undo* for them, so every store now opens a
transaction for each `store-add` and `store-remove`, and logs the writes
made inside `with-transaction`. A write to its objects outside a
transaction is made as before and cannot be undone. A journalled store
refuses such a write, with the restarts chapter 116 described; a store that
is not journalled has no journal to protect, so it lets the write through.

## Where the history lives

The question the issue asked was where the history of changes is kept. A
world in the browser is the last snapshot, a saved copy of its whole heap,
plus the journal of the transactions made since, replayed when the tab
opens again. The history is in the heap, so the snapshot keeps the logs of
the transactions made before it. The question was what replay does with
the transactions made after it.

Before this step, replay did not build logs at all. It read an entry such
as `(:transaction 1 (:set 4 phone "555 0100"))` and made the change; the
entry holds the new value, and nothing in it says what the slot held
before. A world that kept the history in memory only would therefore
reload with a history that stopped at the snapshot, and its first undo
would take back a change from before the snapshot while the later ones
stayed. The issue laid out three options:

1. Keep the history in the world only, and empty it on every reload. Undo
   would not survive a reload, and the tutorial says it does.
2. Write each change's old value into the journal as well,
   `(:set 4 phone new old)`, so that replay could rebuild the history from
   the entries.
3. Build no history, and leave a program to save what it needs and write
   it back in a transaction of its own.

We chose the second, accepting a journal about twice as large for a change
of slots, and an undo itself journalled as `(:undo 1)`, so that replay
undoes too.

When we came to write it, the old values turned out to be in the world
already. Replay starts from the snapshot, and the snapshot is the same
heap the live world had when it wrote the first entry after it. So when
replay is about to apply `(:set 4 phone "555 0100")`, card 4's phone slot
holds exactly the value it held when the live transaction made that
change, which is the old value the live log recorded. Replay reads it
before it writes, and builds the same log the live transaction built:

```lisp
(:set (push (%replay-old-value object (third change)) log)
      (setf (slot-value object (third change))
            (%journal-object (fourth change))))
```

A removal records the place the object was taken from in the same way, and
a `change-class` the layout and slots it replaces, all read from the
object just before replay changes it. At the end of the entry the log goes
into the history, as at the end of a live transaction. An `(:undo 1)` entry
then reverses the newest log in the history, the same one the live world
reversed.

So the journal kept the form it had, new values only, and gained one kind
of entry. It does not grow by the old values, and a journal written before
this step, which has no old values in it, gives its world a history on the
next reload. The guarantee this depends on is the one replay depended on
already: an entry applied to the world it was written in has the same
effect as the transaction that wrote it. Databases call this a *redo-only*
log, and it works for the same reason, a deterministic replay from a known
starting point.

Replay checks an `(:undo n)` entry as it checks any other: the store must
exist and have a change to undo, or the entry is refused with an error,
as a malformed one is.

## What did it cost?

No Rust, and no change to the journal's format beyond the new entry. In
`lisp/library/stores.lisp` the store gained two slots, `history` and
`undo-limit`; `%remember-transaction` keeps a finished log and trims the
history to the limit; `store-undo` opens a transaction in the *undoing*
state, so an undo cut short by Stop leaves the store marked damaged, as a
failed transaction's undo does, walks the log and journals `(:undo n)`.
Replay splits in two, `%replay-undo` and `%replay-transaction`, the second
writing the log as it goes. The method that sees every write to a stored
class now asks first, and alone, whether the object is in a store at all,
which made a write to one that is not, and so `make-instance` of a stored
class, six steps cheaper on the step benchmark.

Three tests in `differential.rs` undo an addition, a removal put back at
its place, a slot, a transaction of several changes and a `change-class`;
replay a journal into an emptied history and undo the same change the live
world would have; and hold a store to its limit, a limit of 0, and a store
that is not journalled.
