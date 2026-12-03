# Measured for being right

> *Where this fits.* Part XII ended at phase 4's gate: a form edited and
> evaluated in the browser. Before phase 5 built presentations, commands
> and the inspector on top of that, we read the whole system again, and
> measured it. This chapter tells what the measuring found and how five
> costs came down: a generic function call, a slot, a new instance, the
> screen's flush and the machine's own stack. Chapter 102 tells what the
> same review found about what happens when something goes wrong, and
> chapter 103 what a compiled unit now warns about and how the review
> changed the roadmap. Chapters 114 and 120 carry the speed work on.

*Status: done on 28 Nov 2026, from the review after phase 4 (#144): its
findings #161 to #166 and #168. The speed targets they led to are #169.*

## A review with a stopwatch

Every phase had ended with a review: one or more readers going through the
code with fresh eyes, looking for what was wrong, and writing an issue for
each thing they found. The review after phase 4 (#144) read the system in
six parts at once and found 54 things, 15 of them serious. Its summary was
that the system was correct and well organised, too slow for its own
tutorials, and that some of what the tutorials stood on was in no phase at
all. Of the first of these it said that the system had been measured for
being right and never for being fast.

That was true, and we had not noticed. The tests compared Quokka's answers
with SBCL's, form by form (chapter 12), and nothing compared how long it
took to give them. The measure that matters here is the **step**, one
instruction of the machine (chapter 25). It is the unit the step budget
counts, the budget that ends a slice and stops a runaway form (chapter
2), and it is the same on every computer, so a
count of steps can be written into a test where a time cannot. A call of
an ordinary function cost 4 steps. A call of a generic function, the kind
CLOS, the Common Lisp Object System, dispatches on the class of its argument (chapter 74), cost 1,446.

Phase 5 was about to put presentations, commands and the inspector on
generic functions, and the tutorials it had to run would draw hundreds of
records a second. So the review's costs were fixed first, on the day it was
read, in this order:

| | At the review | After the fixes |
| --- | --- | --- |
| a generic function call, one argument | 1,446 steps | 131 |
| `slot-value` on an instance | 643 | 143 |
| a reader accessor | 2,079 | 268 |
| `make-instance` of a class with one slot | 11,193 | 1,468 |
| `class-of` a structure | 651 | 52 |
| the flush after 400 lines at the listener | 326.6 M steps, 39 s | 4.6 M, 0.48 s |
| `(fib 30)`, natively | 2.81 s | 2.34 s |

The numbers in the table were taken by hand. What followed from them is a **step benchmark**
(`crates/quokka-bootstrap/tests/steps.rs`, #169): a list of common forms,
each with the number of steps it costs, which a test runs and fails if any
form costs more than the list says. It is a ratchet, like the conformance
baseline of chapter 49: a change that makes a form cheaper writes the new
number in, and from then on nothing may make it dearer without saying so.

## A generic function call

Chapter 74 built dispatch in its plainest form. To call a generic function,
`%dispatch` made a list of the classes of the arguments it dispatches on
and looked the list up in the function's cache, a list of entries searched
in order, each a list of classes with the effective method found for them.
The search was one call of `assoc`, with a test that compared two lists of
classes by `(every #'eq a b)`. Of the 1,006 steps a call took in dispatch,
that test took 882. `every` is a sequence function: it parses its keyword
arguments, works out whether it was given lists or vectors, and calls the
function it is given on each pair, and it did all that for every entry, on
every call.

We took the cost away in three rounds, measuring after each.

The first wrote the comparison as a loop that compares with `eq` and
nothing else, built the list of classes front to back so that it needed no
`reverse`, and stopped searching at the first entry that matched. A call
went down to 338 steps. One thing we tried made it worse: ending the search
loop by its end test, as `do` is meant to be used, in place of a `return`
from the middle cost 213 steps where the `return` cost 198, and we put it
back.

The second round wrote each of those loops as a function that calls itself
in tail position, and that took a call down to 221 steps. The reason is the
cost of entering a `do`. Common Lisp defines `do` as a `block`, so that
`return` can leave it, around a `tagbody`, so that the loop can jump back
to its top (CLHS 6.1). Quokka's machine makes a record on its stack for
each of the two, which is about fifty steps before the loop has done
anything. A function that calls itself in tail position makes no record at
all, since a tail call reuses its caller's frame (chapter 10). Fifty steps
are nothing in a loop that runs a thousand times and a third of the cost in
one that runs twice, which is what a cache search usually does. So
the project's notes now have a rule for code on a path that runs on every call:
write the loop as a function that calls itself, not as a `do`.

The third round added an **inline cache**. In 1984 Peter Deutsch and Allan
Schiffman noticed that most places in a Smalltalk-80 program that send a
message send it to objects of one class, over and over. So they kept, at
each place, the class seen last and the method found for it, and the next
send compared one class with one class and jumped. Quokka keeps the cache
in the generic function rather than at each call, since a call in compiled
code has nowhere to keep one, but the idea is the same: before building
anything or searching anything, compare the argument's class with the
first two entries of the function's cache.

```lisp
(if first
    (let ((class (class-of (cond ((eq single 0) (car args))
                                 ((eq single 1) (car (cdr args)))
                                 (t (nth single args))))))
      (if (eq (car first) class)
          (funcall (cdr first) args)
          (let ((second (car (cdr cache))))
            (if (and second (eq (car second) class))
                (funcall (cdr second) args)
                (%dispatch-in-full gf slots args count (car rest) single)))))
    (%dispatch-in-full gf slots args count (car rest) single))
```

`single` is the position of the one argument the function's methods
dispatch on, worked out when its methods change. When the class matches
neither entry, `%dispatch-in-full` takes the long way, and if it finds the
class further down the cache it moves that entry to the front, so that the
next call with the same class takes the short way. The cache looks at two
entries rather than one because of calls like `make-instance`, which is
called with a class's name and then calls itself with the class, so one
entry would be replaced at every call and never found. A call that takes
the short way now costs 131 steps, 118 for a function with only one method.

An inline cache is not free. Every call that misses it pays for looking
first, about forty steps, and the step benchmark records that too: a call
with no arguments to dispatch on went from 136 steps to 175, one that
dispatches on two arguments from 304 to 343, and a call site that sees ten
classes from 433 to 592. We accepted it, because the calls the screen makes
by the thousand are of the first kind. Chapter 114 found later that the
records a redraw makes are of a dozen classes, which missed this cache
nearly every time, and keyed the one-argument cache on the class itself.

The same review found one more cost in the cache, in when it was emptied.
Defining any class or any method emptied the cache of every generic
function in the world, so the first call of everything after a `defmethod`
took the long way: `make-instance` cost 53,745 steps just after one (#164).
Now `add-method` empties only the cache of the function it adds to, and
only a change that can alter every function's answer, such as a class
redefined, moves the global *epoch* that every cache is checked against.
Chapter 74 tells the epoch, and how two threads share one cache.

## Finding a slot

`slot-value` found a slot by its name with `find`, which, like `every`, is
a sequence function that parses its keywords on every call, given a
`:key` function to read each slot definition's name. Reading the first
slot of an instance cost 643 steps, the third 867 and the tenth 1,804. An
accessor, the function `defclass` writes for a slot, went through a
generic function to the same search, and cost 2,079 steps; `(incf (count
x))`, which reads and writes, about 4,800.

An instance in Quokka is a vector of its slots' values and a *wrapper*,
the object that says which layout of its class the instance has, and the
wrapper keeps the names of the instance's local slots as a vector in the
order of the values. So a local slot's place in that vector of names is the
place of its value, and finding the name is all the work there is:

```lisp
(defun %local-slot-index (object name)
  (and (%instance-wrapper object)
       (progn
         (%ensure-current-instance object)
         (let ((names (%wrapper-slot-names (%instance-wrapper object))))
           (%name-index name names 0 (length names))))))

(defun %name-index (name names i count)
  (cond ((= i count) nil)
        ((eq name (aref names i)) i)
        (t (%name-index name names (+ i 1) count))))
```

`%ensure-current-instance` brings an instance of a redefined class up to
date first (chapter 73), and `%name-index` is the loop written as a
function that calls itself. `slot-value` on the first slot went down to 143
steps and on the tenth to 388, and an accessor to 268. A *shared* slot, one
kept in the class for all its instances, is not in the vector, so it pays
for the search that fails before it is found the old way; on a class of
eleven slots that is about 2,300 steps, and shared slots are rare enough
that we left it there.

The slot protocol of chapter 115 later put a test in front of this path,
and chapter 114 made accessors read their slot's place directly, so that
neither pays for the search at all.

## Making an instance

`make-instance` is defined by the standard as a chain of generic
functions: it calls `allocate-instance` to get the instance, then
`initialize-instance`, which calls `shared-initialize` to fill the slots,
and a program may add methods to any of them (CLHS 7.1). Quokka called each
one, so that a new instance cost five dispatches, and it checked the
initialization arguments against the list of those the class and its
methods accept, a list it built again on every call. An instance of a class
with one slot cost 11,193 steps, and a text record of the display about
21,500.

Most classes have no methods of their own on any of those functions, and
for them the chain always does the same thing. Gregor Kiczales's PCL, the
implementation of CLOS that SBCL's grew from, takes advantage of this with
what it calls a *constructor*: for a class whose instances only the
standard methods make, `make-instance` skips the chain and does its work
directly. We did the same. A class is **plain** for making instances when
the only applicable methods of the three functions are the standard ones,
and a plain class's instance is made and filled without a dispatch.

Two details decide whether this is right. The first is how the system
knows a method is a standard one. The list of standard methods is found
with `find-method`, the standard way to ask a generic function for one of
its methods, right after the `defmethod`s that define them; a copy taken
from the function later could include a method a program had added. The
second is when the answer goes stale. Whether a class is plain is
remembered in `%plain-class-cache`, with the epoch it was worked out in, so
that a program adding an `:after` method to `initialize-instance` moves the
epoch and the class is asked again. The list of valid initialization
arguments is kept per class the same way (`%valid-initargs`). We checked
the result against SBCL with an `:after` method, a `:before` method on
`shared-initialize`, an `:around` method on `allocate-instance`, default
initialization arguments, and a method added and then removed.

`make-instance` went from 11,193 steps to 4,001 with the slot search
above, to 1,979 with plain classes, and to 1,468 once the inline cache was
in; a text record cost 9,207 after plain classes. The
target #169 set was 500, and it was not met that day. Chapter 114 went
further with constructors in PCL's full sense, made for each class, and
the benchmark has it at 641 now. The word *plain* gained a second meaning
in chapter 115, where it means a class whose slots no one watches.

## Four hundred lines

The display (chapter 96) keeps a tree of output records in the world and
sends the page the changes to it as messages when it is *flushed*. The
review printed 400 lines at the listener and timed the flush: 326.6 million
steps, 39 seconds. With 100 lines it was 23 million and with 200 lines 85
million, four times the cost for twice the lines, which is the sign of work
that grows with the square of its input.

The square came from where a new record goes. A record added to a parent
is sent with the identity of the sibling it goes before, so the flush asked
for each new record which shown sibling came after it, and found out by
finding the record's own place in its parent with `position` and walking
every later sibling, asking each through a generic accessor whether it was
on the page yet. Each answer cost about 2,700 steps, and 400 lines asked
`400 × 399 / 2` of them. So the flush now keeps a **memo** for each parent,
the place it last added after and the record there, and a record added
after that one starts from the memo. The memo is a list `(parent tail
last)` bound in `%take-messages`, so it lives for one flush, and anything
that changes a parent's children in some other way during the flush drops
it. That last part is a rule in the project's notes, because forgetting it gives
records sent in the wrong order. The review had proposed one backward pass
over each parent instead; the memo needed no new pass and changed less.

Text was the other half. Printing cost about 5,000 steps a character, and
`write-char` 38,500. A record of text that had grown was sent whole, as
`(:set id :text "...")`, so a listener flushed after every line sent the
whole transcript each time: a hundred lines, each followed by
`finish-output`, sent 209,524 bytes for a few kilobytes of text. And the
vector the text grew in went through `adjust-array` when it was full,
which copied each element for 1,150 steps.

Three changes fixed it. `adjust-array` copies with a plain loop: growing a
vector from 16 elements to 64 went from 73,511 steps to 3,888. A write
grows the text once for all it adds, not once a character. And a text
record remembers how much of its text the page has, `%text-sent`, so that
the flush sends only what came after it:

```lisp
(defun %text-message (record)
  (let* ((text (record-text record))
         (sent (%text-sent record))
         (count (length text)))
    (setf (%text-sent record) count)
    (cond ((null sent)
           (list :set (record-id record) :text (coerce text 'simple-string)))
          ((< sent count)
           (list :append-text (record-id record)
                 (coerce (subseq text sent count) 'simple-string)))
          (t nil))))
```

A text that is replaced and not grown, an editor's after a key, goes
through `%replace-text`, which forgets what was sent, so that the next
message is a `:set`. The listener also flushes every twenty lines rather
than at the end of the form, so that a long output appears as it is
written, and it closes a run of text at 4,000 characters and starts a new
record, so that no one record grows without end.

The flush after 400 lines now costs 4.6 million steps, half a second. A
hundred `write-line`s went from 34.6 million steps and 3.75 seconds to 4.6
million and half a second, and with `finish-output` after each from 209,524
bytes to 6,772. Chapter 111 tells how a record keeps what it sent when
redisplay replaces it with a fresh one, and chapter 120 how the place a
record goes is now found from the end.

## The machine's own stack

The last cost was below the Lisp. A step took 56 nanoseconds natively,
about 18 million steps a second, and 12.5 million in WebAssembly. We
profiled the machine with `sample`, the Mac's profiler, which stops a
program many times a second and records where it was. Of about 2,900
samples, 1,166 were in `slot_at`, the function that reads a slot of a heap
object, and 447 in `Header::decode`. The operand stack (chapter 25) is a
vector in the heap, so every push and pop read the vector's header to find
its length, decoded it, and checked the index against it.

The fix was to remember where the stack is. `Storage::refresh_stack`
stores the stack's first word and its length, and a push or a pop reads
those:

```rust
#[inline]
pub fn stack_get(&self, index: usize) -> Value<'h> {
    assert!(
        index < self.storage.stack_slots,
        "slot {index} is out of range for a stack of {} slots",
        self.storage.stack_slots
    );
    Value::from_bits(self.storage.words[self.storage.stack_at + index])
}
```

A remembered position is only right until the stack moves, and it moves
in three ways: the machine switches to another process's stack, a
collection copies it (chapter 6), or an image is loaded. So the position
is refreshed in each of those places and nowhere else, and the project's
notes say that anything new that sets the stack register must go through
`set_register`, which refreshes it. `Heap::verify` checks that the
remembered position is the true one. `(fib 30)` went from 2.81 seconds to
2.34, about 47 nanoseconds a step; chapter 120 later took a step to about
40.

## What did it cost?

The Rust part was the remembered stack and its checks. The Lisp part was a
rewrite of the dispatch loops and the inline cache, `%local-slot-index`, plain classes
with their cache, the flush memo, `%text-sent` and the `:append-text`
message, and an `adjust-array` that copies with a loop. Calls that miss the
inline cache got about forty steps dearer, which the benchmark records.

What this did not do was reach the targets that #169 set the same day: a
generic call in 100 steps, `make-instance` in 500, a key at the Tower of
Hanoi in 4 milliseconds. Those took two more rounds, after the screen had
presentations and commands on it to measure, and chapters 114 and 120 tell
them, measured each time by the step benchmark that this round began.
