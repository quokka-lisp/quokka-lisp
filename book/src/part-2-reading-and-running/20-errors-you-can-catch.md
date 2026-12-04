# Errors you can catch

> *Where this fits.* Chapter 14 built unwinding, a way to abandon frames and
> deliver a value somewhere further out, and claimed in passing that the same
> machinery is what a condition system needs. This chapter collects on that
> claim. By the end a Lisp program can catch an error the evaluator signals,
> run its cleanups on the way out, and carry on. It is short, because the
> claim was true.

*Status: built, and still all the condition system the cold build's
interpreter has. Chapters 79 to 83 built the rest of Common Lisp's in the
library, and the review after phase 4 made a full heap a
`storage-condition` (chapter 102); this chapter says where each begins.*

## What an error has been until now

An error has been a Rust value. `EvalError::UndefinedFunction("FOO")` goes
into the machine, the machine halts, and the REPL prints it.

```lisp
quokka> (no-such-function)
; the function NO-SUCH-FUNCTION is undefined
```

Which is a perfectly good REPL and a dead end for anything else. Nothing
written in Lisp could *do* anything about that error: not retry, not report
it and carry on, not run a cleanup and re-signal. A compiler that wants to
note a bad form and keep compiling the rest of the file cannot be written
against a system where the first bad form stops everything.

So errors have to become objects the program can catch.

## A condition is an object, not an exception

```lisp
(handler-case (car 5)
  (type-error () 'that-was-not-a-list))
```

The name matters. Common Lisp calls these *conditions* rather than
*exceptions*, and the difference is not vocabulary. A condition is signalled
*before* the stack unwinds, and a handler can in principle decide **not** to
unwind, fixing something and resuming where the problem was found. That is
what `handler-bind` and restarts are for, and it is the part of the system
that makes a Lisp debugger able to repair a running program rather than only
inspect a corpse.

None of that is in this chapter. `handler-case` *does* unwind, so it is the
exception-shaped half of the condition system, and it is what tier 0 needs.
The other half came in phase 3, on the way to the debugger, and it is in the
library: `handler-bind`, whose handlers run where the condition was signalled
with the frames that signalled it still on the stack (chapter 80), and
restarts, the ways out that the code near an error offers to whoever handles
it (chapter 82). The thing being built here is the small half, and it is
still all the prelude has: the cold build's interpreter knows `handler-case`
and nothing else.

## A catch that matches on type

Here is the whole mechanism. Chapter 14's `catch` pushes a frame carrying a
marker, and `throw` unwinds the stack until it finds a frame whose marker is
the one it wants:

```lisp
(catch 'tag ... (throw 'tag 42) ...)
```

`handler-case` pushes a frame carrying **clauses**, and signalling unwinds the
stack until it finds a frame with a clause that matches. The only difference
is the question asked of each frame on the way out: *is your marker this
object?* versus *does one of your clauses want this condition?*

Everything else is reused exactly as it was. In particular `unwind-protect`
cleanups run while a condition unwinds past them, and they run innermost
first, because that code was written in chapter 14 and does not know or care
what kind of unwinding it is helping with:

```lisp
(let ((order nil))
  (handler-case
      (unwind-protect
           (unwind-protect (error "x") (setq order (cons 'inner order)))
        (setq order (cons 'outer order)))
    (error () nil))
  order)                              ; => (OUTER INNER)
```

That is the payoff from building the unwinding machinery once, properly,
rather than building `block` and then bolting on something else later.

### Telling the two kinds of unwind apart

The unwind target register holds a marker for a `throw` and the condition
itself for a signal. The code that walks the stack checks which it has:

```rust
if kind == frame::HANDLER && quokka_vm::condition::is_condition(self.mc, target) {
```

This is where the implementation went wrong, instructively.

A condition started as an `ObjectType::Instance`, a general heap object with
slots, which is exactly what a condition is. But `fresh_marker`, the thing
that makes a fresh identity for a `block` or `catch`, also allocated an
`Instance`. This is the function as it was then; today's, in the
interpreter's `eval.rs`, is the same with the type changed, as the end of
this section tells:

<!-- historical -->
```rust
fn fresh_marker(&mut self) -> Value<'h> {
    self.mc.alloc(ObjectType::Instance, 0)
}
```

So every block marker looked like a condition, and a `return-from` passing
through a `handler-case` was caught by it:

```lisp
(block out (handler-case (return-from out 'returned) (error () 'no)))
; => NO, and it should be RETURNED
```

Worse, a clause naming `error` matched *before* reading the condition's type
slot, so the bug was silent rather than a crash, and the handler simply ran
when it should not have. A clause that did read the slot crashed with "slot 0
is out of range for an Instance of 0 slots", which is what made it findable.

The fix is one line, conditions have their own object type, and the lesson is
older than this project: reusing a type is reusing a name. The collector did
not care, because both are traced objects with slots. Everything above the
collector cared a great deal.

Markers got their own type too, `ObjectType::Marker`, when `defstruct` needed
`Instance` for structures (issue #73), so `fresh_marker` allocates a `Marker`.
Both of the things that were confused here ended up with a type of their own,
each time because something else wanted the one they were sharing.

## What a condition is here, and what it is not

The condition this chapter built is the machine's own object, with three
slots: a type (a symbol), a message (a string or nil), and some data
(`crates/quokka-vm/src/condition.rs`). The interpreter still makes it, and
so does the machine in a world that has no library yet.

The interpreter's matching is **flat**. A clause naming `error`, `condition`
or `t` catches everything; any other clause catches a condition whose type
symbol is `eq` to it. There is no hierarchy, because a hierarchy means
classes, and when this chapter was written classes were phase 3. (Compiled
code does a little better, with the prelude's table of the standard types;
chapter 27 tells it.)

Common Lisp's conditions are CLOS instances, and `handler-case` matches by
*subtype*: `simple-error` is an `error` is a `serious-condition` is a
`condition`, and a program defines its own with `define-condition` and
inherits from any of them. A world with the library has all of that.
Chapter 79 made each condition an instance of a class whose metaclass is
`condition-class`, as in SBCL, and gave the library `define-condition`, so a
program can define a condition with slots of its own and catch it by any of
its superclasses:

```lisp
(define-condition my-error (error) ((file :initarg :file :reader my-file)))
(handler-case (error 'my-error :file "a")
  (simple-error () 'wrong)
  (serious-condition () 'serious))          ; => SERIOUS
```

Chapter 81 sent the machine's own errors, such as `(car 5)`, through the
same signalling, so that a `type-error` in a built world is an instance too,
and knows its datum and expected type. The three-slot object is what the
cold build has before any of that is loaded.

Until then there was a consequence worth noticing: the differential tests
could not check the half a program defines. `(error 'boom)` is not portable,
because SBCL requires `boom` to be a defined condition class, and Quokka had
no way to define one. The portable subset was `(error "text")` and the
condition types the evaluator signals by itself, which is what
`tests/lisp/conditions.lisp` sticks to; the rest was Rust tests. Now
`tests/lisp/condition-objects.lisp` checks `define-condition`, the readers
and the reports against SBCL, and `(error 'boom)` signals a `type-error`,
as it does in SBCL, since `boom` names no condition class.

### The evaluator's errors use the standard's names

When an `EvalError` becomes a condition, it is given Common Lisp's type name:

| Rust error | Condition type |
| --- | --- |
| `UnboundVariable` | `unbound-variable` |
| `UndefinedFunction` | `undefined-function` |
| `WrongType`, `IndexOutOfBounds`, `NotAFunction` | `type-error` |
| `BadSyntax`, `BadCall`, `WrongArgumentCount`, `WrongArgumentsTo` | `program-error` |
| `NoSuchExit` | `control-error` |
| `IntegerOverflow` | `arithmetic-error` |
| `Arithmetic` | the type it carries, such as `division-by-zero` |

So a program written against Common Lisp catches what it expects to, and the
differential tests check that it does: `(handler-case (car 5) (type-error ()
'caught))` agrees with SBCL. The mapping is `classify` in
`crates/quokka-vm/src/condition.rs`.

When this chapter was written the table had six rows, and it has grown rows
since rather than changed shape. A call with a bad keyword argument became its
own `BadCall` (#62), and a compiled function given the wrong number of
arguments its own `WrongArgumentsTo`, which names the function (#110); both
are `program-error`s. Floats brought `Arithmetic` (#17), which carries its own
condition type, since `division-by-zero` and `floating-point-overflow` are
different things to catch. And for a while `BadSyntax` meant two things, a
form the program wrote wrongly and bytecode the compiler emitted wrongly, so a
malformed lambda list stopped the machine as if it were the machine's fault.
Issue #97 split the second off as `Fault`, which is the machine's own and is
in no row of the table: nothing may catch it, because a `handler-case` that
caught it would hide a compiler bug behind whatever the program does about
errors.

### Two errors that were not conditions

When this chapter's work was done, `HeapExhausted` and `BudgetExhausted`
stayed Rust errors and stopped the machine. Neither is a fault in the
program being run. One is the system out of room, the other is the caller
declining to wait any longer (chapter 2). A handler that caught them would
be catching the *machinery* rather than the program, and
`(handler-case (loop-forever) (error () 'caught))` quietly swallowing a
runaway is a worse outcome than stopping.

`BudgetExhausted` is still that way. A full heap is not, any more. Common
Lisp has a condition for it, `storage-condition`, and since the review
after phase 4 (#159, chapter 102) a world with the library signals it, the
way chapter 81 signals every error the machine finds; without the library
the computation still stops. It is a *serious condition* but not
an `error`, so the handler above still does not take it, while a program
that names it can let go of something and carry on. Signalling a condition
needs memory, though, and the heap has just run out. So when an allocation
passes the heap's limit, the machine grants itself a **reserve**, an eighth
more room, once, and signals the condition inside it. Running out of the
reserve as well stops the computation, as running out of the heap did
before.

The reserve has to come back, or a program could be told only once. A
collection takes it back when what is alive has become small again. We
first took "small" to mean below half the limit, and the review after
phase 5 (#250) showed what that cost: a program that answered
`storage-condition` by dropping a third of a cache kept the reserve out,
and the next time the heap filled it was stopped with no condition at all.
Now the reserve comes back as soon as what is alive and the reserve
together fit under the old limit. A handler that freed enough to go on has
freed enough to be warned again. A program that stays near the limit is
told each time round, which is slow, but each time is true. A test sheds a
third of what it holds each time it is told, and is told three times.

The machine finds the heap full in two ways, and both now grant the
reserve. An allocation that passes the limit sets a flag, which the next
step sees. A primitive asked for something that cannot fit, `make-array`
of a thousand elements with nine hundred words left, refuses before it
allocates, and returns the error itself. At first only the flag granted
the reserve, so a refused `make-array` was told with whatever room was
left. Making the condition and reporting it at the top level then filled
that room, and the heap filled a second time. If that happened while the
top level could still catch it, all was well. If it happened only after
the top level had given up the form, which its `abort` restart does by
unwinding to it, nothing was left to catch the second condition and the
machine stopped. Which of the two happened turned on a few hundred words,
so the test above passed from the day it was written and failed the day
the library grew by a help viewer (#336). A second test now fills the heap at eight sizes
a little apart, and failed at most of them before the fix.

## Where the line fell

Small, for once.

| Rust | Lisp |
| --- | --- |
| the condition object and its type matching | `handler-case` (a macro over `%handler-case`) |
| a `HANDLER` frame and its clause search | `ignore-errors` |
| `error`, intercepted in the apply path | |

`error` is intercepted the way `funcall` and `apply` are, and for the same
reason: it unwinds the stack, which is the machine's business and not a
primitive's.

The special operator is `%handler-case`, and the name people write is a
prelude macro over it. That is not ceremony, since `handler-case` **is** a
macro in Common Lisp, over `handler-bind` and `block`, and writing it as an
operator here would have made the count of special operators a lie. Chapter
13's twenty-five only means anything while nothing is quietly added to it.

## What this unlocks, and what was waiting

Three things in the system were already written as placeholders waiting for
this. A `setf` with a bad place expanded into a call to
`%SETF-DOES-NOT-KNOW-THIS-PLACE`, an undefined function, because there was
nothing to signal, and the same went for an odd number of forms. And
destructuring patterns did not check their arity at all (chapter 18), because
emitting a check without something to signal into would have meant inventing
an error mechanism to throw away.

All three can now say what they mean. And the compiler, when it is written,
can report a bad form and carry on to the next one, which is the actual reason
tier 0 asks for this.

---

**References.** Kent Pitman, "Exceptional Situations in Lisp" (1990), on why
conditions are not exceptions and what signalling-before-unwinding buys.
*Common Lisp the Language, 2nd edition*, chapter 29, which is the condition
system's design document and reads like one. CLHS 9 for the standard's
version, and `define-condition` for the half this chapter does not build.
