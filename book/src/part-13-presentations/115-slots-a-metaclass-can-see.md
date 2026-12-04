# Slots a metaclass can see

> *Where this fits.* Chapter 73 built classes and instances, and chapter 78
> the half of the metaobject protocol that lets a program look at classes.
> Chapter 114 made slot access fast. This chapter opens the other half for
> slots: a program can define a class of classes, a *metaclass*, that sees
> every read and write of its instances' slots. The stores of the next
> chapter are built on it.

*Status: done, issue #152, the first sub-step of step G of phase 5 (#209).*

## Why a store needs to see writes

The Rolodex tutorial keeps cards in a journalled store, and a card's phone
number is changed with an ordinary `setf` inside a transaction. When the
transaction ends, the store writes every change it saw to the journal. For
that the store must see the `setf`, and a `setf` of an accessor ends in a
write to a slot, deep inside CLOS, where no library can reach.

The metaobject protocol, as *The Art of the Metaobject Protocol* describes it
and SBCL implements it, answers with four generic functions:
`slot-value-using-class`, its `setf`, `slot-boundp-using-class` and
`slot-makunbound-using-class`. `slot-value` calls the first with the
object's class, the object and the slot's definition, so a method
specialised on a metaclass runs for every slot read of every instance of
every class of that metaclass. Chapter 78 had set this aside as a non-goal.
When the review after phase 4 (chapters 101 to 103) asked how a store
would see writes (#152), it
offered a cheaper protocol of our own: a flag in each class that one generic
function checks only on writes. We chose the standard one, so that a
program written for SBCL's MOP works here.

## Keeping the fast path

The cost was the worry. Chapter 101 had just brought `slot-value` down to
about 140 steps by finding a slot by its place, and a generic function call
on every access would have doubled that. The answer is the one PCL found
for SBCL, and the one chapter 101 already used for `make-instance`: a class
is *plain* while only the system's own methods of the four functions apply
to it, and a plain class's slots are reached as before. Which classes are
plain is worked out from the methods, and kept until a method is added.

Plainness is judged for each of the four functions apart. The stores of
the next chapter watch only writes, so a stored class has a program's method
on the writing function and none on the reading one, and its instances'
slots are read as a plain class's are. The answer for a class is a *mask*,
one bit for each of the four functions, kept with the class until a method
is added; `slot-value` asks about the reading bits, `(setf slot-value)`
about the writing one. A second variable remembers the last instance found
to read plainly, as the next section tells, so reading the slots of one
card after another asks nothing at all.

Everything that reached slots by a shortcut had to respect the line. The
constructor of chapter 114 fills a slot vector directly, so only a class
whose writes are plain gets one; the accessor that reads by place is made
for a class whose reads are plain, and the one that writes by place for a
class whose writes are; and `shared-initialize` writes through the protocol
for a class that is not plain, as AMOP's does, so a store sees the slots a
new card is given. It also asks `slot-boundp-using-class` whether a slot is
still unbound and needs its initform, when that function has a method of
the program's for the class. At first it looked at the slot vector for
that, which a metaclass that keeps its slots elsewhere could not answer;
the review after phase 5 found it (#266), and SBCL asks the protocol. We
ask only when the boundp bit of the class's mask says a program's method
is there, because a store watches writes and leaves boundness to the
system: asking every time a stored card is made cost 270 steps of the
2,700 its making took, and looking at the mask costs 120.

## The shortcut that did not last

We first meant to go one better. While no method but the system's exists
on any of the four, `slot-value` need ask nothing at all, and one variable,
`%slot-dispatch-anywhere`, said so. Turning the protocol on cost
`slot-value` eight steps that way, 151 where it had cost 143. The shortcut
lasted until the next chapter. The stores library defines a method on
`(setf slot-value-using-class)` for its `stored-class`, and the library is
part of every world, so the variable is true from the moment a world is
built, and the shortcut never runs in a world anyone uses. Asking about
the class on every access then cost 66 steps more.

What replaced it is a variable that remembers the *wrapper*, the object
that names an instance's class and the order of its slots (chapter 73),
of the last instance whose class was found plain. The slot functions
compare it with `eq` before anything else, and a second one does the same
with the wrapper of the last instance whose class reads plainly:

```lisp
(defun slot-value (object slot-name)
  (if (and %slot-dispatch-anywhere
           (not (eq (%instance-wrapper object) %plain-wrapper))
           (not (eq (%instance-wrapper object) %plain-reader-wrapper))
           (%slot-dispatching-p object 1))
      (%slot-value-by-protocol object slot-name)
      (%slot-value-directly object slot-name)))
```

A program that reads the slots of one kind of object after another, as
most loops do, finds the wrapper there and asks nothing more. When the
wrapper does not match, `%slot-dispatching-p` finds the metaclass from the
wrappers alone, without `class-of`, and keeps the answer in the two
variables as it goes. A slot access cost 13 steps more than with the
shortcut. The variable `%slot-dispatch-anywhere` is still tested first,
and is nil only while the library is loading, before the stores library's
method exists. What we learned is that a fast
path that depends on nobody using a feature is gone the day the system's
own library uses it, where one that depends on what the last access found
holds whoever uses the feature.

The variable that remembers the last plain wrapper is compared before
anything else, so whatever can make a plain class stop being plain must
forget it. A method on one of the four functions is the obvious way, and
adding one forgets it. The review found two more. A `defclass` could give
an existing class another metaclass, and the class's instances went on
being written as plain ones, past a store that should have journalled the
write. And a metaclass redefined with a new superclass brings that
superclass's methods to every class of the metaclass. Now `defclass`
refuses to change a class's metaclass, as SBCL does, and forgets the
remembered layouts whenever it redefines a class. SBCL itself does not see
the second case: it settles a class's slot functions when the class is
finalized, and a write after its metaclass gains a watching superclass runs
no method, even on a new instance. We follow AMOP's rule that the methods
for the class's class apply, so the test for it is a Rust test,
`a_redefined_metaclass_is_seen_at_once`, outside the files compared with
SBCL.

We first kept one answer for all four functions. It was simpler, and it
made every read of a stored card go through the protocol, and through a
search for the slot's definition with `find` and `:key`, which parses its
keywords on every call. The review after phase 5 (#227) measured a stored
card's reader at 1,567 steps, ten times a plain one, at a time when the
Rolodex's list reads several slots of every card on each redraw. With the
answer split, the same reader cost 146 steps, what a plain class's cost,
and the search is a loop of its own; a write through the protocol went from
1,355 steps to 941. On the step benchmark of 4 December 2026 the reader is
at 145 and the write at 943.

## A program's metaclass

A metaclass is a subclass of `standard-class`. Until now `defclass` accepted
exactly three metaclasses as standard ones; the test now asks the
metaclass's own precedence list. A class of a program's metaclass also asks
AMOP's `validate-superclass` whether it may have a given superclass. Its
default says yes to a superclass of the same metaclass, so `(defclass card ()
() (:metaclass stored-class))`, whose superclass `standard-object` is a
standard class, is refused until the metaclass's author says that standard
classes are fine. SBCL refuses it in the same way, and the stores library
says so for its users. The question is asked the other way round as well: a
standard class whose superclass is of a program's metaclass, `(defclass
plain (card) ())`, asks `validate-superclass` too, and is refused unless a
method allows it. Until #266 our `defclass` checked only that the
superclass's metaclass was made from `standard-class`, and accepted it.

The differential file `slot-protocol.lisp` defines a metaclass that counts
reads and records writes, and compares every result with SBCL's, the
writes `make-instance` makes included.

## What did it cost?

No Rust. In `clos.lisp`, the plainness test, its mask, and the slot
functions' paths through the protocol; in `generic-functions.lisp`, the four generic
functions, `validate-superclass`, and keeping the two wrappers right. A
`slot-value` cost 151 steps where it had cost 143 when this step landed,
and catching a condition 27 more, since making one asks whether its class
is plain. With the wrappers in place of the shortcut, the step benchmark
of 4 December 2026 has `slot-value` at 164 steps, its `setf` at 153, and a
reader accessor at 145; chapter 121 ends with the rest of the phase's
figures.
