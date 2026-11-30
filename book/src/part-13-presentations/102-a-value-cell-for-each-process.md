# A value cell for each process

> *Where this fits.* Special variables are bound *shallowly* (chapter 35):
> the current value lives in the symbol, and a binding keeps the old one on
> the stack. Chapter 90 made that work with several processes by swapping
> every binding at every switch. This chapter gives each process a value
> cell of its own for the variables it binds instead, as SBCL's threads
> have, so that a switch costs the same however deep the bindings go.

*Status: done, issue #175, step B of phase 5, with chapters 101 and 103.*

## What the swap cost

Chapter 90 ended its section on bindings by saying that a switch costs one
exchange for each binding open in the two processes, "which in practice is
a few dozen". The review after phase 4 asked what happens when it is not.
It ran 25 million steps of arithmetic at the bottom of a recursion that
binds one special variable at each level, alone and with one other thread
that did nothing but yield:

| Depth | Alone | With one other thread |
| --- | --- | --- |
| 0 | 2.27 s | 2.37 s |
| 1,000 | 2.14 s | 3.08 s |
| 10,000 | 2.02 s | 9.87 s |

Every yield of the idle thread, and every end of a slice, walked ten
thousand records twice, and at a hundred thousand bindings one switch took
several milliseconds. That is all inside one step of the machine, which
rule 9 says must be short, since a step budget only bounds time if every
step does.

## Three ways to keep a binding per process

We looked at three ways out. The smallest change keeps the swap but walks a
chain of only the binding records, so that blocks, catches and tags on the
stack cost nothing; a switch still grows with the bindings open, so the
fault becomes smaller and stays. *Deep binding*, the other classic scheme
(Baker's *Shallow Binding in Lisp 1.5* compares the two), keeps a process's
bindings in a list and searches it at every reference: a switch is free,
and every read of `*print-base*` becomes a search.

The third is what SBCL does. Each thread has a block of *thread-local
storage*, and a special variable that has ever been bound has an index into
it, the same in every thread. Reading the variable looks at the thread's
slot at that index, and only if it is empty at the symbol's global value.
Binding writes the slot. A switch changes which block is current, which is
one pointer. It was the largest change of the three, and we chose it,
because it removes the fault rather than reducing it and because it is how
the implementation we compare against works.

## How Quokka does it

A symbol has a seventh slot, `CELL`, which is `nil` until the symbol is
first bound dynamically and then a small integer, handed out from a counter
the heap keeps. Each process has a **bindings vector**, one cell per index,
which the new register `Bindings` holds for the running process and the
process saves and loads with its other registers. A cell holds the
process's own value, or a marker, `NO_CELL`, when the process has not bound
the symbol and sees the global value. Everything is in `binding.rs`, and
reading is a few lines:

```rust
pub fn value<'h>(mc: &Mutation<'h>, symbol: Value<'h>) -> Value<'h> {
    match own_cell(mc, symbol) {
        Some((bindings, index)) => mc.slot(bindings, index),
        None => mc.slot(symbol, symbol::VALUE),
    }
}
```

The marker cannot be the unbound marker that already existed. After

```lisp
(let ((*x* 1)) (makunbound '*x*) (boundp '*x*))
```

the process's `*x*` is unbound, and `boundp` must say so; if "unbound" also
meant "no binding here", the global value would show through. So `NO_CELL`
is a second marker, as invisible to Lisp as the first.

Binding pushes the same record it always did and writes the cell, growing
the vector to twice its size if it is too short; the record keeps whatever
the cell held, the marker included, and unbinding puts it back. A new
thread starts with no vector at all, so it sees every variable's global
value and not the bindings of the thread that made it, which is SBCL's rule
too.

The compiler's own state rides on this. Chapter 91 bound the compiler's
globals at the base of every thread so that three threads compiling at once
would not meet; that still works unchanged, and the bindings now live in
each thread's cells.

## What it bought, and what did it cost?

The same test, two million steps of arithmetic below ten thousand bindings,
now takes 2.61 seconds beside a yielding thread and 2.56 alone. A switch
saves and loads one register more and walks nothing.

Every reference to a global variable now reads one slot more, `CELL`, and
for a variable that is bound, the vector and its cell. Every symbol is a
word larger. The swap code is
gone from `process.rs`, and the image's scalars hold the register and the
counter, which is the second of phase 5's three changes of image format.
`each_process_has_its_own_bindings` in `differential.rs` checks the rules
above, and the fixpoint held without a change.
