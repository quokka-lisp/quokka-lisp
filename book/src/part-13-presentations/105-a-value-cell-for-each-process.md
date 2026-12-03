# A value cell for each process

> *Where this fits.* Special variables are bound *shallowly* (chapter 35):
> the current value lives in the symbol, and a binding keeps the old one on
> the stack. Chapter 90 made that work with several processes by swapping
> every binding at every switch. This chapter gives each process a value
> cell of its own for the variables it binds instead, as SBCL's threads
> have, so that a switch costs the same however deep the bindings go.

*Status: done, issue #175, step B of phase 5, with chapters 104 and 106;
indices are given back since #247 and checked on load since #244, after
phase 6.*

## What the swap cost

Chapter 90 ended its section on bindings by saying that a switch costs one
exchange for each binding open in the two processes, "which in practice is
a few dozen". The review after phase 4 (chapters 101 to 103) asked what happens when it
is not.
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

## Giving an index back

An index belongs to a symbol, and symbols die. A gensym, the fresh
uninterned symbol a macro makes so that its names cannot clash with yours
(chapter 15), is garbage as soon as nothing refers to it, and the collector
reclaims it like any other object. Its index is the one thing that outlives
it, if nobody takes it back.

As we first built this, nobody did. The counter only went up, and a
bindings vector only grew. The review after phase 5 (#211) bound 300,000
gensyms once each with `progv`, the operator that binds symbols chosen at
run time:

```lisp
(dotimes (i 300000) (progv (list (gensym)) (list i) nil))
```

The world was 4 MB larger afterwards and stayed so, every collection
copied 300,000 empty cells, and a thread that later bound one more
variable allocated a vector of 300,001 cells inside a single instruction.
Few programs do that on purpose, but a world is kept for months, and a
program that generates code at run time does it without meaning to. SBCL
has the same shape, and the message it ends with is "thread local storage
exhausted".

We considered two cheaper answers. One was to write the limit down and
leave it. The other, which the review recommended, gave no index to an
uninterned symbol at all and bound those through a short list in the
process: a few dozen lines, and the collector untouched. We chose to have
the collector free the indices instead, because it also covers a symbol
that was interned and later uninterned, and because it keeps one way to
bind a variable where the other answer had two.

The collector already visits every live object once, so it learns which
indices are held, and by whom, for the price of a table. As its scan passes
a symbol with an index, it notes where in the new space that symbol is:

```rust
if header.object_type == ObjectType::Symbol {
    let cell = Value::from_bits(to[scan + HEADER_WORDS + symbol::CELL]);
    if let Some(n) = cell.as_fixnum().and_then(|n| usize::try_from(n).ok()) {
        if let Some(holder) = holders.get_mut(n) {
            *holder = scan;
        }
    }
}
```

After the flip, the live indices are renumbered 0, 1, 2 and so on, in the
order they had, with no holes. Each holder gets its new index written into
its `CELL`, the counter becomes the number of live indices, and
`binding::close_up_cells` moves every process's cells to match: a live
cell moves down to its new index, and every other cell is emptied, so that
the next symbol given that index does not find an old value waiting in it.
Because the order is kept, an index only ever moves down, and one pass
upwards through a vector moves every cell without overwriting one it has
yet to read. A vector much longer than the counter now needs is replaced by
a shorter copy.

Renumbering is safe only if nothing but the symbol remembers its index.
Nothing does. A binding record on a stack names its symbol, not the index,
and looks the index up again when it unbinds; compiled code names symbols
too; and Lisp has no way to read an index at all. A symbol that is bound
somewhere is alive, because its binding record names it, so closing up can
never undo a binding in progress.

We did not start with renumbering. The first version left live indices
where they were, freed the dead ones, and handed those out again lowest
first. The test for this, which binds 100,000 gensyms, found the world
260 KB larger afterwards, where it should have been no larger at all. The
cause was a hole above a live index. Between two collections nothing is
free, so during the loop the counter climbed past thirty thousand; a
system special variable that happened to be bound for the first time at
that moment took an index that high, and since that symbol lives for
ever, the vectors had to keep 32,768 cells to hold it. Closing up makes
the length of a vector depend only on how many live symbols hold an
index, never on when each was first bound, and it needed less code than
the free list it replaced.

Nothing new goes into an image. Saving collects first, so the saved
counter is already as low as it can be, and the image format did not have
to change. `a_dead_symbols_cell_index_is_freed` runs the loop above twice,
with 100,000 gensyms each time, and the saved world comes back within a
few kilobytes of where it started.

The counter and the indices are things the machine trusts, and an image is
read from a file. The review patched them in saved images and resealed the
checksum (#244). A counter of 2^62 made the first binding panic, because
the index no longer fit a fixnum. A counter of 2^40 made it ask for a
vector of 2^40 cells, and the operating system killed the process. A
counter of 0 was worse, because nothing failed: the new variable was given
an index another variable already held, and from then on the two shared a
cell and the world answered nonsense. `Heap::verify`, which every loaded image
passes, now checks that the counter fits the heap and that every symbol's
index is below it and held by that symbol alone; and growing a vector asks
whether the heap has room before it allocates, so a binding that cannot get
its cell fails as a full heap, before it has pushed a record that would
have no cell to restore.

The binding records themselves had an older gap of the same kind. The
check follows the chain of records on every stack, and it looked inside
each record that resumes in a function, but it took the symbol a binding
record names on trust. Undoing a binding reads that symbol's index, and a
host that starts a new computation first undoes every binding the last
one left on the stack. So an image whose binding record named the number 5
instead of a symbol loaded without complaint and panicked at the first
form typed (#245). The check now requires a symbol there.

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
