# Leaving early

> *Where this fits.* Everything so far has computed values that flow *up* the
> frame stack, one frame at a time. This chapter is about the seven operators
> that leave a computation from the middle of it. By the end you will be able
> to write a search that gives up the moment it finds what it wants, a loop
> that jumps backwards, and a file handle that closes however the body ends.
> All seven rest on one mechanism, and that same mechanism is what a condition
> system needs, so chapter 20 gets most of its work done for free.

*Status: built in tier 0. Markers have their own object type since chapter 20,
and the restarts and handlers this chapter looked ahead to came in phase 3
(chapters 80 and 82); this chapter tells both.*

## The thing that cannot be built out of what exists

Here is a search that gives up as soon as it finds what it wants:

```lisp
(block search
  (walk-the-tree big-tree
    (lambda (node)
      (if (interesting-p node)
          (return-from search node)))))
```

`walk-the-tree` is thirty frames deep by the time `return-from` runs. Those
thirty frames are all waiting for values: a `cons` wants its second argument, an
`if` wants its test. Every one of them must be abandoned, and the node has to
appear as the value of the `block` as if nothing in between had ever happened.

The machine from chapter 9 cannot do that. It has exactly one way to move a
value, which is to hand it to the top frame and let that frame decide. To
discard thirty at once there is nothing to build on.

The same shape appears four more times. A `throw` that unwinds to a caller. A
`go` that jumps backwards to a label. A cleanup that must run even though its
body is being abandoned. None of them is expressible as "return a value".

## A third half-step

Chapter 9's machine alternates between two halves. **Eval** looks at a form,
**Return** hands a value to the top frame. This chapter adds a third, **Unwind**,
which discards frames until one matches, running any cleanups it passes on the
way. It needs one more register, saying what to match. With it the machine's
registers were these, as this chapter left them:

```rust
pub enum Register {
    Control,  // the form being worked on
    Env,      // where names are looked up
    Value,    // the result the last step produced
    Stack,    // frames
    Unwind,   // what an unwind is searching for, or nil
}
```

That is the entire addition: seven operators, one new mode, one new register.

The interpreter has one register more than that, `Values`, which multiple
values added for the same reason ([More than one answer](23-more-than-one-answer.md)).
The `Register` enum in `heap.rs` has eleven variants: the other five belong to
the bytecode machine (chapter 25), its requests to the host (chapter 31) and
its processes (chapters 90 and 105).

## Three ways in, one way through

`return-from`, `throw` and `go` look like three different features. They are
three ways of finding a target, and nothing else:

```rust
// return-from: look the name up in the environment
let marker = env::lookup_marker(mc, env, env::BLOCK, name);

// go: the same, in the tag namespace
let marker = env::lookup_marker(mc, env, env::TAG, tag);

// throw: no lookup at all — the tag IS the target, and the stack is searched
```

Once a target is in hand all three do the same thing: put it in the Unwind
register, put the value in Value, switch mode. The loop that follows does not
know or care which operator started it.

The surface syntax hides that uniformity completely. The Common Lisp
specification describes these as five separate operators with five separate
sections, and underneath they are one mechanism and three lookups.

## Lexical and dynamic

The difference that matters is not between the operators but between two ways of
finding a target.

`block` and `return-from` are **lexical**. The block name is bound in the
environment, so `return-from` can only reach a block it can *see* in the source:

```lisp
(block done
  (helper))          ; helper cannot return-from done.
                     ; It is not written inside the block.
```

`catch` and `throw` are **dynamic**. The tag is an ordinary value, and `throw`
searches the frame stack at run time:

```lisp
(catch 'done
  (helper))          ; helper CAN (throw 'done ...).
                     ; It need not know the catch exists.
```

Both are useful and the trade is clear. Lexical is safe, in that you can see
every place that might jump, and so can the compiler. Dynamic is flexible: a
library function can abandon a computation on behalf of a caller it has never
heard of, which is exactly what an error does.

Most languages give you only one. `return` and `break` are lexical; exceptions
are dynamic. Common Lisp is unusual in exposing both as separate primitives
rather than one general mechanism, and that honesty is useful, because you say
which you mean.

## Why the target is an object rather than a name

```lisp
(defun f (n)
  (block b
    (if (= n 0)
        (return-from b 'bottom)
        (f (- n 1)))))

(f 5)
```

Five calls are in flight, each inside a `block b`. The innermost
`return-from b` must reach *its own* block, not the outermost one with the same
name.

So a block's identity is not its name. On entry, `block` allocates a **fresh
object** that is equal to nothing but itself, binds the name to it, and stores
it in the frame. `return-from` looks up the name, getting the marker for the
block it is lexically inside, and unwinds to the frame holding *that* object.

```rust
fn fresh_marker(&mut self) -> Value<'h> {
    self.mc.alloc(ObjectType::Marker, 0)
}
```

A zero-slot object: one word, no contents, useful only for being distinguishable
from every other one. The same trick gives `tagbody` its identity.

Had the name been the target, the recursion above would have returned to the
wrong frame, and only when the names collided, which is to say in recursive
functions, which is rare enough that it could have shipped.

A marker has an object type of its own, `Marker`, and that was a correction.
We first allocated markers as `Instance` objects, the nearest type to hand,
and that held until conditions arrived and turned out to be `Instance`
objects too, so every block marker looked like a condition.
[Errors you can catch](20-errors-you-can-catch.md) tells that story.

## `tagbody` and `go`: the primitive loop

`tagbody` is the strangest operator in Common Lisp and one of the most
important.

```lisp
(tagbody
   top
     (setq n (+ n 1))
     (if (< n 5) (go top)))
```

A body containing *labels*, which are bare symbols, and forms. Execution runs
the forms in order, skipping labels, and `go` jumps to just after one. It always
yields `nil`.

This is assembly language with parentheses, and almost nobody writes it
directly. Its importance is entirely in what expands into it: `do`, `dotimes`,
`dolist` and `loop` are all macros over `tagbody` and `go`. Common Lisp has
perhaps twenty iteration constructs and one iteration *primitive*, which is why
they can all exist without twenty implementations in the VM, and why a language
with no `tagbody` must either build looping into the compiler or do without.

`go` is also the odd one out in this chapter, since it does not *leave* a
computation, it jumps within one. The machinery is identical all the same:
unwind to the tagbody's marker, then resume at the labelled point. That it fits
without alteration is a decent argument that the machinery was the right shape.

## `unwind-protect`

```lisp
(unwind-protect
     (process file)
  (close file))
```

The cleanup runs however the body ends: normally, or because something unwound
straight past it. The second case is the one that costs.

An unwind is in the middle of discarding frames. It reaches an `unwind-protect`
frame. The cleanup forms are ordinary Lisp, so they must be *evaluated*, which
means Eval mode, a fresh stack of frames, possibly calls. And when that is done
the unwind has to continue to wherever it was going, with the value it was
carrying. So the unwind pauses.

```rust
if kind == frame::PROTECT {
    self.pop();
    let cleanup = self.mc.slot(f, frame::PROTECT_CLEANUP);
    let env = self.mc.slot(f, frame::PROTECT_ENV);
    let value = self.all_values();
    let resume = frame::make_cleanup(self.mc, value, target);
    self.push(resume);
    return self.begin(cleanup, env);
}
```

`make_cleanup` builds the frame that remembers, and `begin` is ordinary Eval.
The `CLEANUP` frame holds both the values being carried and the target being
sought. (It first held one value, read from the `Value` register; chapter 23
made it keep all of them.) When the cleanup finishes and returns to it, it
restores them and restarts the unwind. Without that frame, `unwind-protect`
would be a comment: the cleanup would run and the unwind would have forgotten where it was going.

Two details fall out of this arrangement. Cleanups nest innermost first, because
the unwind meets the inner frame first; a test pins that, since it is the only
order that makes sense and the sort of thing an implementation could get
backwards without anyone noticing for months. And the body's value survives
while the cleanup's is discarded, so `(unwind-protect 'kept 'discarded)` is
`KEPT`. That also needs the saved value in the frame, since the cleanup
overwrites the Value register as it runs.

## Measuring, and the test that guards the test

Two claims in this chapter are about *stack depth*, which means they should be
measured rather than inferred from the fact that nothing crashed.

A `tagbody` loop must run in constant space. Otherwise every looping macro in
the language inherits a limit from the construct it expands into:

```rust
let (deepest, answer) = deepest_stack(
    "(setq n 0) (tagbody top (setq n (+ n 1)) (if (< n 20000) (go top))) n", 50);
assert_eq!(answer, "20000");
assert!(deepest < 20);
```

Twenty thousand iterations, fewer than twenty frames, because the tagbody frame
is *replaced* each time rather than pushed.

And then the one that guards it:

```rust
// 200 nested catches
assert!(deepest > 200 && deepest < 1_000);
```

Nested `catch`es must grow the stack. A catch is a frame that has to be there to
be found, and a machine that dropped frames it should have kept would sail
through the first test while being catastrophically wrong, so something has to
assert that the stack still grows where it should.

This is the third time the book has made this point, and it generalises past
tests of depth. Whenever a test asserts that something is absent, ask what else
would make it absent.

## `nil`, for the fourth time

Chapter 11 left `nil` undecided and said what would settle it. Here is the next
instalment, arriving exactly where that chapter predicted.

```lisp
(block nil
  (return-from nil 'done))
```

`(block nil ...)` is not an edge case. It is what `loop`, `do` and `dolist` all
expand into, and what a bare `return` targets. And `nil` is not a symbol in
Quokka, so `block` and `return-from` need a special case:

```rust
fn is_block_name(&self, v: Value<'h>) -> bool {
    self.mc.is_symbol(v) || v.is_nil()
}
```

That was the fourth, after two in `intern` and one in the printer, and it was
the last. It is also not one of the three sources chapter 11 listed: packages,
`symbol-plist` and `symbol-name` were the predicted costs, and block names were
not on the list. The places a decision costs something are more numerous than
enumerating them suggests, which was the argument that finally settled it.
[The trouble with nil](11-the-trouble-with-nil.md) is the ending: `nil` is a
real symbol now, living in a region of the heap the collector never moves, and
the special case shown above has been deleted.

## A tooling lesson

When this work was pushed, SBCL disputed fifteen lines of the new test file. The
cause was one word: an accumulator called `log`, and `CL:LOG` is the logarithm.
Binding a `COMMON-LISP` symbol is undefined behaviour, and SBCL's package lock
refuses.

This had happened before, with `car`. The obvious reading is that the same
mistake was made twice and more care was needed. That reading is wrong, and the
difference is the useful part.

`CAR` was carelessness. It looks exactly like a Common Lisp symbol, and the rule
was written down, in the file next to the tests, and ignored. `LOG` does not
look like one, and neither do `count`, `search`, `last`, `merge`, `values`,
`step`, `time`, `space`, `union` or the several hundred other ordinary English
words among the standard's thousand external symbols. Following that rule
requires recalling membership of a thousand-element set, every time you name a
variable. Nobody can do that, and asking them to is not a safeguard.

So the two failures need different fixes. The first needs attention. The second
needs a lookup:

```lisp
(defun cl-symbol-p (s)
  (and (symbolp s)
       (not (null s))
       (not (eq s t))
       (multiple-value-bind (found status) (find-symbol (symbol-name s) :cl)
         (and found (eq status :external) (eq found s)))))
```

A script, `scripts/check-cl-names.lisp`, that walks every test file and fails
with the offending name. It runs under SBCL, before the oracle
(`scripts/oracle.sh`), because SBCL knows what is in the package, which is a
better answer than approximating the list by hand.

A rule that can be followed needs discipline, and a rule that cannot be followed
reliably needs a machine. Telling them apart is the skill, and they look
identical from the outside, because both present as somebody getting it wrong
again.

Its first version crashed on the literal `(1 . 2)`, because it recursed with
`remove-if-not`, which needs a proper list. A checker that crashes on valid
input is worse than no checker, since its failure looks like the thing it was
meant to detect. It is a walk over car and cdr now, total by construction.

## What this unlocks

Seven operators, and the thing they were really for came after them.

A **condition system**, meaning `error`, `handler-case`, `signal`, and the
restarts that make "errors are conversations" true, is built from exactly this
machinery. When this chapter was written none of it existed, and we predicted
its shape: `handler-case` would be a `block` plus a dynamically found handler,
a restart would be `catch` with a protocol, and a handler that runs *during*
an unwind, with the option to resume rather than continue, would be
`unwind-protect`'s pause with a decision attached. All of it had something to
be built from, which is why group B came before the rest of tier 0 rather than
after it.

The first part came sooner than we expected.
[Errors you can catch](20-errors-you-can-catch.md), six chapters on and still
in tier 0, builds `error`, `signal` and `handler-case` out of the unwinder
without adding a mode to it, and `handler-case` is the `block` and handler we
predicted. The rest came in phase 3 and took a different shape. A handler
bound by `handler-bind` runs where the condition was signalled, before any
frame is discarded, with the frames that signalled it still on the stack
(chapter 80), so it is not a pause inside an unwind at all. And a restart made
by `restart-case` leaves by `go` to a tag in a `tagbody`, as the standard
describes it (chapter 82): the lexical exits were enough, and `catch` was not
needed.
