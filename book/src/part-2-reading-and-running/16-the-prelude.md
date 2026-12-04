# The prelude

> *Where this fits.* Chapter 15 built macros. This chapter spends them. Up to
> now every word Quokka understood was a word some Rust function recognised;
> from here on there is a file of Lisp that the system reads at startup, and
> most of what a user types is defined in it. By the end you will know how a
> language carries its own vocabulary, why `defun` is not special, and what it
> costs to move a feature from the implementation into the language it
> implements.

## Two kinds of language

Here is a question that sounds pedantic and is not. When you write

```lisp
(when (ready-p x) (go-ahead x))
```

in Common Lisp, what *is* `when`?

In most languages the answer is "a keyword", a word the compiler knows, listed
in a grammar, implemented in the compiler's own source. If you want a different
one you file an issue and wait a few years.

In Common Lisp the answer is "a macro, defined in a file, in Common Lisp". It
is not privileged. You could write it yourself in three lines, you could
redefine it, and the one the standard describes is written in the same
language as the one you would write. The *implementation* contains perhaps
twenty-five forms that cannot be defined this way (chapter 13). Everything
else, meaning `when`, `unless`, `cond`, `and`, `or`, `dolist`, `case`,
`defstruct`, and in a real CL about a thousand more, is a library.

The file that holds the first of them is conventionally called the **prelude**
(or the "runtime", or "the Lisp side"). Quokka's is
[`lisp/prelude.lisp`](https://github.com/quokka-lisp/quokka-lisp/blob/main/lisp/prelude.lisp),
and this chapter is about getting it to load, what went in it, and the two
bugs that appeared the moment it did.

## Where the file lives

A prelude has to be *somewhere* when the system starts. Reading it off the disk
next to the binary is the obvious answer, and it is wrong here twice. Rule 2
says the core VM crate has no host dependencies, so no `std::fs`. Rule 2 also
says every commit builds for `wasm32`, where "the file next to the binary" is
not a thing that exists, because a browser has no directory to look in.

So the text is compiled into the binary:

```rust
/// The prelude source, compiled into the binary.
///
/// Changing `lisp/prelude.lisp` therefore forces a rebuild, which is correct:
/// it is part of the system, not configuration.
pub const PRELUDE: &str = include_str!("../../../lisp/prelude.lisp");
```

`include_str!` is a Rust macro that reads a file **at compile time** and
leaves its contents in the binary as a string constant. The VM carries its own
Lisp. Native and browser builds get the same bytes, which also means they
cannot drift apart, which is the same property the differential tests exist to
check, obtained here for free.

There is a pleasing symmetry in that. The Rust macro `include_str!` runs when
the compiler builds the VM; the Lisp macros in the file it includes run when
the VM builds its own vocabulary. Both are code arriving before the thing that
uses it starts.

### It is scaffolding

Interpreting the prelude at every start is not the plan. Phase 1 saves an
**image** (chapter 7), the whole heap written to a file, and an image already
contains everything the prelude *did*: the symbols, the macro objects, the
closures, all sitting in the heap where they were left. Booting from an image
skips this module entirely.

That is the same shape as the bootstrap itself: do the slow thing once, keep
the answer, never do it again. The prelude loader is a stand-in for an image.
That held: since phase 1 a world starts from its image and never runs this
loader. What still calls it is the interpreter's own world: the cold build,
which makes the first image, the bootstrap REPL, and the interpreted leg of
the differential tests.

When this chapter was written the prelude cost about 2,500 heap words, roughly
20 KB, and a few milliseconds. That was small enough to ignore, and we measured
it anyway, since a number nobody writes down is a number that doubles without
anyone noticing. The test began with a limit of 4,000 words. It is in
`crates/quokka-bootstrap/src/unit/boot.rs`:

```rust
#[test]
fn booting_costs_a_known_amount_of_heap() {
    let mut heap = Heap::new();
    install(&mut heap).expect("the prelude boots");
    heap.collect();
    // A moving target, deliberately. 2,476 words when the prelude was
    // only `defun` and the conditionals; 4,246 once it also had the
    // sequence functions, hash tables and `macroexpand`; 7,905 after
    // `setf`, `defstruct`, conditions and multiple values; 8,192 once
    // `make-string` and `copy-seq` arrived with issue #26. About 64 KB.
    // ...
    //
    // The point is not the number but that raising it is a deliberate
    // act with a failing test attached — the same job as
    // `the_table_order_is_pinned`. Each rise should be explainable by
    // what was added; this one is.
    let words = heap.used_words();
    assert!(
        words < 15_300,
        "the prelude now costs {words} live words after a collection"
    );
}
```

The cost did not stay small. The comment records each rise with what caused
it, and the part shortened above goes on through expanders that take the form
and an environment, `setf` functions, the condition types, the obarray's index,
phase 3's frames, debugger and processes, and phase 5's cell index in every
symbol. The limit is raised by hand each time, which is the point of having it.

## Loading it

The loader is twenty lines, and one detail in it is worth stopping on:

```rust
loop {
    form_number += 1;
    // Read and evaluate inside one `mutate`, because a `Value` cannot
    // leave one. The reader itself holds no values — only an offset into
    // the text — so it is free to live across the boundary.
    let outcome = heap.mutate(|mc| match reader.read(mc) {
        Err(e) => Some(Err(BootError::Read(e))),
        Ok(None) => None,
        Ok(Some(form)) => match eval_now(mc, form, BOOT_BUDGET) {
            Ok(_) => Some(Ok(())),
            Err(error) => Some(Err(BootError::Eval { form: form_number, error })),
        },
    });
    ...
}
```

Each form gets its own `mutate`. Chapter 4 established that a `Value` cannot
leave a mutation, which is what the lifetime brand enforces, so reading a form
and evaluating it must happen inside the same one. But wrapping the *whole
file* in a single `mutate` would be a mistake: no collection can happen inside
a mutation, so the entire prelude would allocate with no collector allowed to
run. Per-form mutations let the collector work between them.

The `Reader` can live outside the loop because it holds no `Value`s, only an
offset into a slice of characters. That it compiles at all is the brand telling
the truth about what is safe.

Note also `form_number`. When a prelude form fails you want to know *which
one*, and "form 8" is a thing you can count to. This is not hypothetical: it
is how the first boot failure was diagnosed, below.

## What went in

### defun

The first entry in the prelude is the one this chapter exists for. Before it,
`defun` was a special operator written in Rust. In Common Lisp it is a macro,
and it became one here. This is the macro as that step wrote it:

<!-- historical -->
```lisp
(defmacro defun (name args &body body)
  `(progn
     (%set-symbol-function
      ',name
      (lambda ,args
        ,@(if (%mentions-return-from name body)
              (list (cons 'block (cons name body)))
              body)))
     ',name))
```

Today's, still in `lisp/prelude.lisp`, differs in two ways (#78). It also
accepts a name `(setf name)`, which
[Functions named (setf name)](../part-6-self-hosting/66-setf-functions.md)
is about, and it hands the body to `%block-body`, which puts any leading
declarations and documentation string in front of the block, where they
still belong to the function; inside the block a `special` declaration was
an ordinary form and declared nothing.

One new primitive was needed. `%set-symbol-function` writes a symbol's
function cell, which is the one thing `defun` does that Lisp previously had no
way to say. Common Lisp spells this `(setf (symbol-function 'name) f)`, but
`setf` is itself a macro, and it has to expand into *something*, so the writer
comes first and the sugar comes later. The `%` marks it as Quokka's own rather
than Common Lisp's, which is what rule 6 asks for while there are no packages
to put it in.

### The bug that moving it exposed

CLHS says the body of a `defun` is wrapped in a **block named after the
function**. That is what makes this work:

```lisp
(defun find-it (x)
  ...
  (return-from find-it hit)
  ...)
```

The Rust `defun` did not do it. Nobody noticed for the entire life of the
function, because an omission inside a Rust function is invisible: there is no
line that is missing, just behaviour that never happens. SBCL answered `ZERO`
and Quokka answered `error`, and no test asked.

Writing it as a macro made the omission a thing you could see, because the
expansion is a list and the block is a word in it. That is the argument for
moving code above the line, and it is not about line counts. A policy written
in the language it governs can be read by the people who are governed by it.

### The regression that followed immediately

Adding the block broke tail calls.

A `block` pushes a frame. A frame outstanding at a call is precisely what
tail-call elimination must *not* have (chapter 10). So

```lisp
(defun count-down (n) (if (= n 0) 'done (count-down (- n 1))))
```

went from constant frame-stack usage to one frame per call. The test said so
within a minute:

```text
the stack reached 20002 frames; a tail call grew it
```

Twenty thousand frames for twenty thousand calls. Note what did *not* happen:
nothing crashed. The frames live in Quokka's own heap, not Rust's call stack
(chapter 2), so the program still produced the right answer and merely used
memory proportional to the recursion depth instead of none. A design decision
quietly stopped being true, and only a test that measured the stack caught it.

Real Common Lisp compilers fix this by flow analysis: if nothing returns from
the block, the block is dead and is deleted. Quokka does the crude version of
the same thing, a tree walk at expansion time:

```lisp
(%set-symbol-function
 '%mentions-return-from
 (lambda (name form)
   (if (consp form)
       (cond ((eq (car form) 'return-from)
              (if (consp (cdr form)) (eq (car (cdr form)) name) nil))
             (t (or (%mentions-return-from name (car form))
                    (%mentions-return-from name (cdr form)))))
       nil)))
```

If the body mentions `(return-from name ...)` anywhere, emit the block;
otherwise do not. The errors it can make are asymmetric, which is what makes
it acceptable. A false positive, where the body quotes the *symbol*
`return-from` in some data, costs one frame and nothing else. A false negative
would be a real bug, and there is exactly one way to get one, which the prelude
says out loud rather than hiding. A *macro* in the body that expands into
`(return-from name ...)` is not visible to this walk, and would fail with
"there is no exit named NAME here". Nothing in Quokka's own sources does that.
A real fix is to expand the body first, which needs `macroexpand-all`, which
needs the full lambda-list machinery, so it waits. Writing the limitation down
is what makes it a known gap rather than a surprise.

### What this does not fix

The tree walk restores tail calls for functions that do not use `return-from`.
It does nothing for functions that do.

```lisp
(defun plain   (n) (if (= n 0) 'done (plain (- n 1))))
(defun blocked (n) (if (= n 0) (return-from blocked 'done) (blocked (- n 1))))
```

Both recurse in tail position. Measured at five thousand deep:

| | deepest frame stack |
| --- | --- |
| `plain` — no block emitted | **2** |
| `blocked` — block emitted | **5002** |

One frame per call. At a hundred thousand, `blocked` exhausts the heap and
`plain` does not.

The evaluator cannot simply pop the block frame when it makes the tail call,
tempting as that looks. The call *is* in tail position of the block, so the
block's value is the call's value and the frame appears to be dead. But a
closure can carry the block's marker out of the block and use it later:

```lisp
(defun f () (register-callback (lambda () (return-from f 'later))))
```

If the frame were popped, that callback would have nothing to unwind to.
Proving it cannot happen means proving no closure escapes, which is flow
analysis, which is a compiler's job and not a tree-walking interpreter's.

This is where the line between interpreter and compiler normally sits. SBCL's
compiler optimises `blocked` happily, and ten million iterations return `DONE`.
SBCL's *interpreter*, with `sb-ext:*evaluator-mode*` set to `:interpret`, does
not:

```text
 97: SB-EVAL::EVAL-BLOCK
 98: SB-EVAL::EVAL-BLOCK
 99: SB-EVAL::EVAL-BLOCK
100: SB-EVAL::EVAL-BLOCK      ← control stack exhausted
```

The same frames, accumulating for the same reason. Quokka is in good company,
and degrades better: its frames are in its own heap, so it stops with a
`HeapExhausted` error rather than a native stack overflow. Note also that
nothing that previously worked became slower, since before `defun` emitted a
block, `return-from` inside a function simply did not work at all.

So this is deferred, deliberately, and the decision is worth stating in full
because "we will fix it in the compiler" hides two things.

The first is that the compiler will not fix this, for either evaluator. The
interpreter never got the fix, and today it hardly needs it. It lives in a
crate of its own, `quokka-bootstrap`, and what it runs is the cold build,
which interprets the prelude and the compiler so that the compiler can
compile the first world. Otherwise it runs only the interpreted leg of the
differential tests and the bootstrap REPL (`quokka bootstrap`). A form typed
into a world, a call of `eval` and a macro's expander are all compiled code
run by the bytecode machine. And the compiler does not remove the cost from
compiled code either: `%compile-block` in
`lisp/compiler/compile.lisp` cancels tail position inside a `block`, for the
same reason, because the block's record has to outlive the call. Compiled,
`blocked` still takes a frame a call, and `(blocked 1000000)` returns `DONE`
only because a compiled frame is a few words on a stack that grows.

When this chapter was written we saw it differently. We expected the
interpreter to stay in use after the compiler arrived, running the REPL,
`eval`, macro expansion during compilation and the bootstrap, so the real
decision seemed to be whether the interpreter would ever get the fix, and we
answered probably not, as in SBCL. That expectation was a premise nobody had
checked. Chapter 24 found it and reversed it: the interpreter became the
bootstrap evaluator only, and is cold once the first world is built.

The second is that the nearer obstacle is not flow analysis at all. A sound
interpreter-level fix is available: the block's marker can only escape through
a closure, so a body containing no `lambda` cannot leak it, and *that* block
frame could be popped on a tail call. But the test for "contains no `lambda`"
is another tree walk with the same blind spot as the one above, since a macro
in the body could expand into one. Building a second analysis with the same
known hole is worse than building neither. Both become sound once bodies can be
fully expanded, so the real ordering is `macroexpand-all` first, interpreter
fix second and optional, compiler third and independent.

`a_block_in_the_body_still_defeats_the_tail_call` in `eval.rs` pins the
numbers above, so that if the figure ever drops, somebody did it on purpose.

### A constraint this puts on the compiler

The interpreter has to run the compiler once, before any compiler exists to
optimise it (that is the bootstrap, and it is the whole of phase 1). So the
compiler's own sources inherit this limitation: a function in them that both
uses `return-from` and recurses in tail position will accumulate frames while
being interpreted.

In practice this is unlikely to bite, because compilers recurse over program
text and symbol tables, at depths in the hundreds, nowhere near a heap ceiling.
But it is a real constraint on a file that has not been written yet, which is
exactly the kind of thing that is obvious while writing this chapter and
invisible six months later.

### Where that helper is defined

```lisp
(%set-symbol-function '%mentions-return-from (lambda (name form) ...))
```

Not `defun`. It cannot be `defun`, because `defun` is what it is for: the macro
calls it while expanding, so it has to exist before `defun` does.

This is the bootstrap problem in miniature, and the solution is the same one
the whole project uses, which is to write one thing by hand, in terms of what
already exists, and use it to get the convenient version. `defun` expands into
`%set-symbol-function` and `lambda`, so writing a function with
`%set-symbol-function` and `lambda` directly is simply doing by hand what
`defun` is about to automate. Two lines of inconvenience break the circle.

### The conditionals and connectives

```lisp
(defmacro when (test &body body)
  `(if ,test (progn ,@body) nil))

(defmacro unless (test &body body)
  `(if ,test nil (progn ,@body)))
```

That is the entire implementation of `when` in Quokka, and essentially the
entire implementation of `when` in any Common Lisp.

`cond` is more interesting, because it expands into a use of *itself*:

```lisp
(defmacro cond (&rest clauses)
  (if (null clauses)
      nil
      (let ((clause (car clauses))
            (rest (cdr clauses)))
        (if (null (cdr clause))
            (let ((once (gensym)))
              `(let ((,once ,(car clause)))
                 (if ,once ,once (cond ,@rest))))
            `(if ,(car clause)
                 (progn ,@(cdr clause))
                 (cond ,@rest))))))
```

A macro that expands into itself is not a loop. Each expansion handles one
clause and hands the rest back to `cond`, so every round is one clause
shorter, and the empty case stops it. The result is a nest of `if`s exactly as
deep as the number of clauses, which is what you would have written by hand,
produced by a program instead.

The awkward case is a clause with no body. CLHS says `(cond (x))` returns *x's
value*, so the test cannot simply be evaluated twice: `(cond ((pop queue)))`
would pop twice. It is bound to a `gensym` instead, for exactly the reason
chapter 15 gave.

`and` and `or` are the same shape, and they illustrate why macros and not
functions:

```lisp
(defmacro and (&rest forms)
  (cond ((null forms) t)
        ((null (cdr forms)) (car forms))
        (t `(if ,(car forms) (and ,@(cdr forms)) nil))))
```

A function receives values, and `(or (safe-p x) (blow-up x))` must be able to
*not call* `blow-up`. Short-circuiting is control flow, and control flow is
the thing functions cannot do to their own arguments.

### And some ordinary functions

```lisp
(defun cadr (x) (car (cdr x)))
...
(defun not (x) (null x))
...
(defun length (sequence)
  (cond ((null sequence) 0)
        ((consp sequence)
         (labels ((walk (rest n)
                    (if (endp rest) n (walk (cdr rest) (+ n 1)))))
           (walk sequence 0)))
        (t (%sequence-length sequence))))
```

`cadr` in Rust would be a primitive nobody could change. Here it is a
line of Lisp and adds nothing to the Rust.

`length` is written with the tail recursion from chapter 10: the recursive call
is the last thing `walk` does, so it runs in constant frame stack however long
the list is. When this chapter was written `length` took only a list, and
`walk` was the whole of it. Vectors and strings came later (chapter 19), and
for anything that is not a list it now asks the primitive
`%sequence-length`. No iteration construct was needed to write any of this. `tagbody`
exists (chapter 13) and the prelude does not use it once, because tail
recursion is iteration when the evaluator is honest about tail calls.

The helper is a `labels` rather than a global, so the prelude does not leave
names lying about that nobody asked for.

## Why the order of the file matters

There is no forward reference and no second pass. Each form is evaluated as it
is read, so anything a form uses must already exist. `cond` comes before
`and`, because `and` is written with `cond`. `defun` comes after both, because
it uses them.

This stops being advice and becomes a boot failure very quickly. The helper
above was first written as `(not (consp form))`, and `not` is defined further
down the file:

```text
prelude form 8 failed: the function NOT is undefined
```

Which is a good error, since it names the form by number, so the file can be
opened and counted. That is `form_number` earning its keep, from twenty lines
up.

## Did anything actually move?

Honest accounting, since this chapter has been pleased with itself for a
while:

| Left Rust | Arrived in Rust |
| --- | --- |
| `eval_defun`, ~25 lines | `%set-symbol-function`, ~10 lines |
| one special operator | `symbol-function`, ~10 lines |
| | `boot.rs`, ~60 lines |

The Rust core got **bigger**, so anyone selling this as a line-count win is
selling something.

What actually changed is three things:

1. A bug was fixed that had been invisible for as long as the function
   existed, and fixed in a way that makes the next such bug visible too.
2. The special operator count is honest. `defun` is a macro in Common Lisp,
   and Quokka listing it as an operator was a lie about the language it claims
   to implement.
3. The mechanism exists. `boot.rs` is paid for once, and every macro from here
   on, meaning `dolist`, `push`, `case`, `defstruct`, and eventually most of
   the compiler, adds nothing to the Rust at all. That is the whole
   argument for rule 1, and it only starts paying from the second customer
   onwards.

### What stayed, and why

`lambda` did not move, although it is also a macro in Common Lisp, expanding
to `(function (lambda ...))`.

The reason is that `function` has to turn a lambda expression into a closure
no matter what, since capturing the environment is a primitive act and not
something Lisp can do to itself, so `eval_lambda` cannot leave the Rust core.
Making the *symbol* a macro as well would move no work, only a dispatch. The
line is in the right place already, and moving something across it for the sake
of tidiness is not an improvement.

`defmacro` stays too, and permanently. A macro that defines macros has to
bottom out somewhere, and that somewhere is the bootstrap floor.

## What this unlocks

The prelude is a file now, and files grow. The next entries in it are
`dolist`, `dotimes`, `push`, `pop` and `case`, all macros over `tagbody` and
`let`, all of them Lisp, none of them costing a line of Rust. After that
`defstruct`, which needs vectors first.

That was the plan, and half of it held. `defstruct` did go into the prelude,
in chapter 21. The other five went to the library instead, in phase 2
(chapter 45), because the prelude was being written for one reader, the
compiler, which never needed them: it walks its lists with functions that
call themselves. They are Lisp and cost no Rust, as predicted, but they live
in `lisp/library/lists.lisp` and `lisp/library/setf.lisp`.

And eventually the compiler, which is the point of all of it: a Lisp program
that Quokka interprets once in order to never have to interpret anything
again.

---

**References.** CLHS 3.1.2.1.2.2 for what a macro call means, and the `defun`
entry for the implicit block. Peter Seibel, *Practical Common Lisp* (2005),
chapters 3 and 8, for what a prelude of macros feels like to use. Christian
Queinnec, *Lisp in Small Pieces* (1996), chapter 10, on bootstrapping a
library in the language it extends.
