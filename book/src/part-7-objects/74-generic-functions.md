# Generic functions

> *Where this fits.* Chapter 73 gave every object a class and let a
> program define its own with `defclass`. A class on its own only
> describes data. This chapter adds the half of CLOS that chooses code by
> class: generic functions and their methods. With it, the system can be
> extended by adding a method for a new kind of object instead of editing
> a function that lists every kind it knows. The printer, the debugger and
> the inspector in later chapters are all extended this way.

*Status: done, issue #124. Phase 3, step A, sub-step 3.*

## Choosing code by class

Suppose a program draws shapes, and each kind of shape has its area
computed differently. Without generic functions, one function holds every
case:

```lisp
(defun area (s)
  (typecase s
    (circle (* pi (r s) (r s)))
    (square (* (side s) (side s)))))
```

Adding a triangle means editing `area`, and the next function that cares
about the kind of shape, and every one after it. A generic function splits
the cases into *methods*, which can be defined anywhere, by anyone:

```lisp
(defgeneric area (shape))
(defmethod area ((s circle)) (* pi (r s) (r s)))
(defmethod area ((s square)) (* (side s) (side s)))
```

The parameter list `((s circle))` says that this method applies when its
argument is a circle. `circle` is the method's *specializer*. When `area`
is called, the system finds the methods whose specializers its arguments
satisfy and runs the most specific one. A method may specialize on every
required argument, not only the first, which is what CLOS calls *multiple
dispatch*: `(defmethod meet ((a circle) (b square)) ...)` runs only for a
circle meeting a square. Most object systems, including Smalltalk's, Java's
and Python's, choose code by the first argument alone, the receiver of a
message.

A specializer can also be `(eql 7)`, which applies only to the object 7,
and a method can be on a built-in class such as `integer` or `string`, on
a structure type, or on `t`, which every object belongs to.

## When several methods apply

Usually more than one method applies. A small circle is a circle and a
shape, so methods on all three apply to it. CLOS orders them from most to
least specific (CLHS 7.6.6), comparing their specializers one argument at a
time. An `eql` specializer is the most specific. Of two classes, the one
that comes first in the argument's class precedence list (chapter 73)
wins:

```lisp
(defun %more-specific-p (a b args order)
  (dolist (i order nil)
    (let ((sa (nth i (%method-specializers a)))
          (sb (nth i (%method-specializers b))))
      (unless (eq sa sb)
        (return (cond ((%eql-specializer-p sa) t)
                      ((%eql-specializer-p sb) nil)
                      (t (let ((cpl (%class-precedence-list (class-of (nth i args)))))
                           (< (position sa cpl) (position sb cpl))))))))))
```

ORDER is normally the arguments from left to right, so the first argument
decides before the second. `defgeneric`'s `:argument-precedence-order`
option changes it.

Running only the most specific method would waste the others, so the
ordered methods are combined into one *effective method*. In *standard
method combination* (CLHS 7.6.6.2) a method without a qualifier is a
*primary* method, and the most specific primary method runs. It can pass
control to the next one in the order by calling `call-next-method`,
perhaps with new arguments, and `next-method-p` says whether there is a
next one. Methods qualified `:before` and `:after` run before and after
the primary methods, every one of them, for their side effects; their
values are thrown away. An `:around` method wraps all of it and decides by
calling `call-next-method` whether the rest runs at all. This is how an
`:after` method on `initialize-instance` can fill in a slot computed from
the others, without touching the code that made the instance.

## Building the effective method

A method's code is a function of two arguments: the list of arguments it
was called with, and the effective method of the methods after it, which
`call-next-method` calls. An effective method is a function of the
argument list. So a chain of primary methods is built by giving each
method the rest of the chain as its next:

```lisp
(defun %method-chain (methods last)
  (if (null methods)
      last
      (let ((function (%method-function (car methods)))
            (next (%method-chain (cdr methods) last)))
        (lambda (args) (funcall function args next)))))
```

The around methods are a chain in the same way, ending in a function that
runs the `:before` methods, the primary chain and the `:after` methods. So
the whole effective method is a handful of closures, made once.

We could have built it as a Lisp form and compiled it, as SBCL does. The
compiled form would run faster. But it would mean calling the compiler
from inside a function call, and when we wrote this the compiler's
globals were shared by the whole world, so a compilation started by a call
in one thread could have mixed its code with a compilation under way in
another. Closures needed none of that, and the compiler is called only
when `defmethod` itself is compiled. The obstacle went soon afterwards:
each thread now binds the compiler's globals at its base (chapter 91), and
chapter 77 calls the compiler from dispatch, once per cache miss, for a
method combination defined in the long form. The standard combination
still builds closures, which a miss can make without compiling anything.

`call-next-method` and `next-method-p` are local macros that `defmethod`
wraps around the method's body. A call of `call-next-method` expands into
a call of `%call-next-method` with the method's arguments, or the ones it
was given, and the next effective method:

```lisp
(macrolet ((call-next-method (&rest more)
             (list '%call-next-method
                   (if more (cons 'list more) ',args)
                   ',next ',method))
           (next-method-p () '(if ,next t nil)))
  ,call)
```

A macro costs a method that does not use it nothing, since it is gone once
the body is compiled. Only a body that takes one of them as a function,
`#'call-next-method`, gets local functions made with `flet` instead,
because a function needs a closure, and a closure is an allocation on
every call. Either way a closure that outlives the method, such as one the
method returns, can still call the next method afterwards, as the
standard allows. They began as local functions, made only for a body
whose text mentioned them, to save that allocation; a macro that expanded
into `(call-next-method)` then met an undefined function, because the
text it came from did not mention the name, and the local macros replaced
them (#187).

## The discriminating function and its cache

A generic function is the funcallable instance of chapter 73. Its function
is a *discriminating function*, the same small closure for every generic
function, which hands the arguments to `%dispatch`. Finding the applicable
methods and sorting them is the slow part of a call, and it depends only
on the classes of the required arguments. So dispatch makes a list of
those classes and looks it up in the generic function's cache. On a miss
it computes the effective method and keeps it under that key. This is the
idea of AMOP §1.8 and of PCL's caches, in its plainest form: a list of
entries searched in order. It is still how a function whose methods
dispatch on two or more arguments finds its effective method, but most
calls never reach it, because two faster paths now stand in front of it,
which the next section tells.

An argument with an `eql` specializer needs more care, because two objects
of the same class may need different methods: 7 and 8 are both fixnums,
but only 7 matches `(eql 7)`. Where some method has an `eql` specializer
for an argument, an argument equal to one of those objects is keyed by its
specializer rather than by its class.

A cache is right only as long as the methods and the classes stay as they
were. Adding or removing a method changes which methods apply, and
redefining a class can change a precedence list. So each generic function
remembers the *epoch* its cache was filled in, and a single global epoch
changes whenever a class is defined; a call that finds its generic
function's epoch out of date empties the cache first. A method added or
removed empties only its own function's cache. At first it moved the
global epoch too, and loading a file of methods then made every call in
the world a miss until the file was done (#164). A dozen functions are
the exception, `make-instance`, `print-object` and the slot functions
among them, because other caches are worked out from their methods, and a
method on one of those still moves the epoch (`%epoch-functions`).

Our first epoch was a number, incremented each time. It broke the test
that a world rebuilt twice is the same world word for word (chapter 42):
the counter went on counting through each rebuild, so the second rebuild
held a larger number than the first. Resetting it at each rebuild would
have been worse, since a generic function whose cache dated from an old
epoch could then meet a new epoch with the same number. Now each epoch is
a fresh cons compared with `eq`, which no stale cache can ever match, and
which a rebuild allocates at the same place every generation.

## What the plain cache cost

The list of entries was easy to get right, and it was slow. When we first
measured the system for speed, after phase 4 (chapter 101), a call of a
generic function with one argument cost 1,446 steps where an ordinary call
cost 4. Of the 1,006 steps it spent in dispatch, 882 went into comparing
two lists of classes with `every`, which parses its keyword arguments
each time it is called, for every entry the search passed.

Two chapters replaced the plain search for the commonest calls, and left
it behind them for the rest. Chapter 101 put an *inline cache* in front of
it, the idea of Deutsch and Schiffman's Smalltalk-80: `%dispatch` compares
the class of the one argument a function dispatches on with the first two
entries of the cache, and calls the effective method it finds there with
nothing built and nothing searched. Chapter 114 keyed the cache of such a
function on the class itself, compared with `eq`, so that a call that
misses those two entries, as calls on a dozen record classes in turn did,
builds no list either. Everything else goes to `%dispatch-in-full`, which
checks the arguments, renews the cache for a new epoch, and searches or
fills it. Chapter 114 also gave a reader that is the only applicable
method an effective method that reads the slot by its place, after one
look at the instance's wrapper; this is PCL's optimised accessor. On the
step benchmark of 4 December 2026 a generic call with one argument costs
132 steps and a reader accessor 145.

## Two threads and one cache

The cache was written for one thread, and phase 3 brought several. The
review after phase 5 (#211) found what that did to it (#254). Computing an
effective method takes thousands of steps, and the scheduler may end a
thread's slice anywhere in them. Suppose a listener form running in its own
thread calls `probe` on an integer for the first time, and while it is
computing, the command loop's thread evaluates a `defmethod` of `probe` for
integers. `add-method` empties `probe`'s cache. Then the first thread
resumes, and puts the effective method it computed, from the methods as
they were before the `defmethod`, into the cache that was just emptied.
Every later call on an integer finds it there and never runs the new
method, with no error, until something empties the cache again.

The review could not make it happen with three thousand method changes
under ordinary preemption, but made it happen at once with a pause in the
right place. The test does the same: it wraps
`%compute-effective-method` so that the computing thread waits, once,
after computing, until the main thread has defined the new method.

The issue suggested the obvious repair: note something before computing,
and store only if it is unchanged afterwards. Two questions came up in
building it. The first was what to note. The cache itself will not do,
because an emptied cache is `nil`, and it may well have been `nil` before
the computation began, so a cache emptied in between looks untouched. This
is the *ABA problem* of lock-free programming: a value that went from A to
B and back to A looks as if it never changed. The list of methods nearly
does, but `remove-method` may hand back a tail of the old list, which is
`eq` to a list the function had before. So each generic function got a
slot of its own, its *generation*, which `add-method` and `remove-method`
replace with a fresh cons, as the epoch is a fresh cons (a counter would
again make two rebuilds differ).

The second question was what "store only if unchanged" means when the
check and the store are two steps and a slice can end between them. If the
`defmethod` falls in that gap, the stale entry goes in anyway. We tried
storing first and checking afterwards, emptying the cache again if the
generation had moved; that leaves the stale entry in the cache for a few
steps, and a call made in another thread after the `defmethod` had
returned could still run the old method once. A check followed by a change
cannot be made safe by ordering alone. So the check and the store happen
under a small lock,
`%dispatch-lock`, and so does emptying the cache, whether for a new method
or for a new epoch:

```lisp
(let* ((generation (aref slots 14))
       (emf (%compute-effective-method gf args)))
  (%with-dispatch-lock
    (when (and (eq (aref slots 14) generation)
               (eq (aref slots 6) epoch)
               (eq %dispatch-epoch epoch))
      (%set-gf-cache gf (cons (cons key emf) (%gf-cache gf)))))
  emf)
```

The lock is taken as a mutex is (chapter 91): one compare-and-swap that
no process switch can interrupt, and a yield while another thread holds
it. It is held for a handful of instructions and never
while anything is computed, so a thread almost never finds it taken. The
computation itself stays outside the lock, which is what makes it cheap: a
thread that loses the race has merely computed an effective method that it
uses once and does not keep.

The other caches kept with the epoch, a class's constructor and the
initargs it accepts among them, had the same fault in a smaller form: they
read the epoch *after* computing what they kept, so an answer from before a
change was stamped with the epoch that the change began. Each now reads the
epoch before it computes, on the branch that computes, so an answer from
before a change is stamped with the old epoch and never taken again. These
need no lock, because a stamp is written once with what it was computed
from.

Reading the epoch first is only right if the epoch moves *after* the
change it stands for, and the review of this fix found one place where it
moved before. `defclass` made the new epoch as soon as it had set the
class's name and slots, and only then set its superclasses and worked out
its precedence list. A call in between, in another thread, worked out an
effective method from the old precedence list and kept it with the new
epoch. The test redefines a class `pup` to have `dog` as a superclass in
one thread, pauses it inside `%refinalize`, and calls a generic function
on a `pup` from the main thread; with the old code `dog`'s method never
applied afterwards. `defclass` now makes a new epoch again once the class
is whole, and once more if it fails and restores the old class.

One cache was left with the gap. The slot functions keep the wrapper of
the last class they found plain, one with no method of a program's on
`slot-value-using-class` and the rest, and compare it with `eq` before
anything else, on every slot access. A lock around keeping it would cost
more than the wrapper saves, so a thread keeps the wrapper and then looks
at the epoch again, and `add-method` moves the epoch before it forgets the
wrapper. A wrapper kept from before a new slot method is then always
forgotten, by one side or the other, but in the few steps between keeping
it and looking again, a slot access in another thread may still go past
the new method once.

The cost is two steps on a call that misses the first two entries of the
cache, where the epoch is now bound before it is looked at, and nothing on
a call that hits them; that path came out one step cheaper, because it now
reads the stamp before the cache instead of after.

## The rest of CLOS becomes generic

Chapter 73 made `make-instance`, `initialize-instance`,
`shared-initialize` and the slot accessors ordinary functions, because a
generic function is itself an instance and could not exist before classes
did. Now they are generic, with standard methods that do what the
ordinary functions did. The standard methods call each other through the
generic functions (`make-instance`'s calls `initialize-instance`, which
calls `shared-initialize`), so a program's methods on any of them run.
The workers in `clos.lisp` that do the real work have names beginning with
`%`, and `clos.lisp` defines no function with a public name.

That last rule came from the warm rebuild. It reloads `clos.lisp` before
`generic-functions.lisp`, and if `clos.lisp` defined an ordinary
`make-instance`, each rebuild would first replace the generic function
with that ordinary function, and `generic-functions.lisp` would then make
a new generic function. Every method a program had added to
`make-instance` would be lost. The rebuild test now defines a generic
function and a method before rebuilding and checks afterwards that
`#'make-instance` is the same object and the method still applies.

Making instances checks its initialization arguments against the slots'
`:initarg`s, and now also against the keyword parameters of the applicable
`initialize-instance`, `shared-initialize` and `allocate-instance`
methods (CLHS 7.1.2). An `:after` method with `&key extra` makes `:extra`
a valid argument to `make-instance` for its class.

## A test that took twenty gigabytes

The fixpoint test (chapter 42) describes every function in the world in
C1, C2 and C3 and compares the descriptions, walking each function's
constants. It walked any other object by its slots, down to a depth of
64. A generic function's slots lead to its methods, their classes, the
classes' subclasses, their wrappers and back, and a walk bounded only by
depth follows every branch of that graph. The first full test run after
this sub-step took 24 minutes and 20 gigabytes of memory before the
operating system stopped it. An instance is not something the compiler
produced, so the test now describes one by its class's name, and the run
takes under a minute again. The other half of the fixpoint, comparing C2
and C3 word for word, still covers every byte of every method.

## What the review found

A review of the finished work ran some sixty probes in Quokka and in SBCL
side by side, and five of them disagreed. Our plan said that `defmethod`
on a name holding an ordinary function would replace the function, which
seemed friendly; CLHS and SBCL make it an error, and the review showed
why: `(defmethod reverse ((x integer)) x)` replaced `reverse`, which the
reader calls, and every form typed after it failed. It is an error now. A
method with `&rest` but no `&key` had been counted as accepting every
keyword, which CLHS 7.6.5 says it does not. An `:argument-precedence-order`
that left out a parameter was accepted and then dispatched on the wrong
argument. Redefining a class left the reader methods of its old definition
in place, so a reader the class no longer had still worked. And
`make-instance` cost about twenty thousand steps on 26 November 2026, a
third of them spent working out again, on every call, which keywords the
class's initialization methods accept; that answer waits in a cache now,
kept with the epoch, and the cost came down to about half. The speed work
of chapters 101 and 114 took it much further, with plain classes and a
constructor made once per class: on the step benchmark of 4 December 2026
`make-instance` of a class with one slot costs 641 steps. Each of these
has a test beside the others.

## What did it cost?

No Rust: all of it is Lisp, in `generic-functions.lisp`. The file
runs while the library is still loading, before `eval.lisp`, and that
showed in three places where it reached for something not yet defined
(`lambda-list-keywords`, `special-operator-p`, and `fdefinition`, which
asks `special-operator-p`). ansi-test's count rose only a little, to
10,034, because most of its CLOS tests also print instances, use
`with-slots`, or signal conditions, which came in the next sub-steps.
Method combinations other than the standard one came in sub-step 6
(chapter 77).
