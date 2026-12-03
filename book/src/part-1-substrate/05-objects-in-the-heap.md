# Objects in the heap

> *Where this fits.* The contract is settled, so now the thing it protects can
> be built. This chapter is about what is actually stored in memory and, mostly,
> about one question that sounds like a detail: walking through the heap, how do
> you know where one object ends and the next begins? Get it wrong and the
> collector in the next chapter corrupts everything it touches.

*Status: built in phase 0. The heap has many more kinds of object since,
and its growth policy and the condition for a full heap came after (#85,
#159, #250; chapter 20 tells the condition); this chapter tells both.*

Chapter 1 settled what a single value looks like, and chapter 3 said the heap is
an array of words with objects as runs of adjacent words in it. This chapter is
about the runs.

## Two kinds of object

Cons cells are two words: a car and a cdr, with no type field and no length. The
tag on the reference already says "this is a cons", and every cons is the same
size. That is why cons cells were given a whole tag of their own in chapter 1.
They are the overwhelming majority of objects in a running Lisp, and the tag
buys them a representation with no overhead whatsoever.

Everything else gets a header: a symbol, a string, a vector, a closure. The
first word says what the object is and how many slots follow it:

```text
 index    0        1       2       3
        ┌────────┬───────┬───────┬───────┐
        │ header │ slot0 │ slot1 │ slot2 │
        └────────┴───────┴───────┴───────┘
          Vector / 3 slots
```

The header has to carry the length because, unlike conses, these objects vary in
size, and something has to be able to tell where one ends. That something is the
garbage collector, and it is where the interesting problem appears.

## Where does one object end?

The collector walks to-space linearly: start at the beginning, look at an
object, step over it, look at the next. (Chapter 6 explains why it walks rather
than recurses; for now take it as given.)

To step over an object you need its size. For a headed object the header says,
and for a cons it is two. So at every position the collector has to answer one
question: am I looking at a header, or at a cons cell's car? It cannot tell from
where it is, because both are the first word of an object and they occupy
exactly the same kind of position.

```text
          ┌────────┬───────┬───────┐
   ... ?  │  ????  │       │       │   is this a header, or a car?
          └────────┴───────┴───────┘
```

Get this wrong once and every subsequent step is wrong. The collector would read
the middle of one object as the start of another, step by a nonsense amount, and
corrupt the heap in a way that surfaces somewhere else entirely.

## Three ways to tell them apart

The first is to give cons cells a header too, so that every object looks the
same and the problem evaporates. It also makes the most common object in the
system 50% bigger, three words instead of two, on every cell of every list. For
a language built out of lists that is a tax on everything.

The second is to put conses in their own region, allocating cells from one area
and headed objects from another. Each region is then homogeneous and the walk
knows what it is walking. This works, and Lisp machines did organise memory into
areas for related reasons, but it costs two allocation pointers, two scan
pointers, and a collector that handles two spaces instead of one: real
complexity, paid forever, in the part of the system that has to stay small
enough for one person to read. When we chose, that Rust also had a budget of
15,000 lines, which we later dropped (chapter 4 tells why).

The third is to make a header impossible to mistake for a value. If no
legitimate value can ever have the bit pattern of a header, the test is one
comparison and costs nothing at all.

There is room for that, because chapter 1 left some. Immediates, tag `101`,
carry a five-bit subtag, of which exactly two were used: one for `nil`, `t` and
the unbound marker, and one for characters. Thirty are spare. Reserve one, never
hand it out, and a header becomes a bit pattern that no value can hold:

```text
header:   [ length : 48 ][ type : 8 ][ subtag 31 : 5 ][ 101 ]
```

A cons cell's car is a value, and values cannot carry subtag 31, so a car can
never impersonate a header. The walk is a single test, and conses stay two
words.

```rust
pub(crate) const fn is_header(self) -> bool {
    self.is_immediate() && (self.0 & SUBTAG_MASK) == SUBTAG_HEADER
}
```

## Believing it versus checking it

That argument is sound, and an argument is not a test. The claim "no value can
look like a header" is exactly the sort of thing that is true when written and
quietly false three features later, when someone adds a subtag and picks a
number. So there are two tests, aimed at different failure modes.

One runs every interesting value past `is_header`: every singleton, every tag,
the boundary fixnums, ten thousand pseudorandom fixnums, and characters
including `\0` and the highest code point. None of them may say yes.

The other walks a deliberately awkward heap:

```rust
let awkward = mc.cons(
    Value::character('q'),
    Value::fixnum(i32::MAX as i64).unwrap(),
);
```

The car is a character, an immediate with the same tag as a header, differing
only in the subtag, and the cdr is a large fixnum, a word with plenty of bits
set. Those are the two words most likely to be misread. The test walks the heap
with the same logic the collector uses and asserts that it recovers the exact
set of objects *and* lands precisely on the end rather than overrunning. The
second assertion matters as much as the first, because a walk that finds the
right objects but finishes one word late has still lost, and would have
corrupted everything after it.

## What the type is for

The header's type field is not just for printing. It answers a question the
collector cannot work out for itself: are this object's slots values?

A vector's slots are values and must be traced. A string's slots are characters,
a code object's are bytecode, and a bignum's are magnitude limbs. Trace those
and the collector follows numbers as if they were references, reading the letter
`q` as "the object at index 29", copying whatever is there, and writing a
corrupted reference back into your string.

So the distinction lives in the type, and everything depends on it:

```rust
pub const fn slots_are_values(self) -> bool {
    (self as u8) < 64
}
```

Types whose slots are traced are numbered below 64, raw ones at 64 or above.
The discriminants are chosen so the question is a comparison, which creates a
hazard: adding a new type on the wrong side of that line is a silent
heap-corrupting bug, invisible at the call site and invisible in review, because
the line is a number rather than a word.

The defence is a test that names every type explicitly and asserts which side it
is on. It would have been easy to write `assert!(ObjectType::String as u8 >= 64)`
and feel covered. When there were eight types the test named all eight, and we
reasoned that adding a ninth without thinking would show up as a test that did
not mention it.

That reasoning half held. There are twenty-six types now: sixteen whose slots
are traced, below 64, from symbols and vectors to frames and processes, and
ten raw ones from 64 up, strings in three layouts, code, bignums, doubles and
the packed arrays. The test, `raw_types_are_not_traced`, names all ten raw
types, so every type whose words are text or numbers is checked to stay on
its side. But it names only eight of the sixteen traced ones. Frames,
environments, macros, conditions, functions, standard and funcallable
instances and processes each went in without being added to it, because a
test that does not mention a type does not fail, and so nothing told us. A
traced type put above 64 by mistake would have its references ignored by the
collector, and the objects they named reclaimed while still in use. Making
the test name every type, from a list the compiler keeps complete, is #317.
The accessors follow the same
principle: `slot` and `raw_slot` panic if used on the wrong kind of object.
Loudly wrong beats quietly wrong when the alternative is a collector reading
text.

## Allocation, and a small deliberate cost

```rust
pub fn alloc(&mut self, object_type: ObjectType, slots: usize) -> Value<'h> {
    assert!(
        slots <= MAX_OBJECT_SLOTS,
        "object of {slots} slots exceeds the {MAX_OBJECT_SLOTS}-slot header field"
    );
    let at = self.storage.alloc(HEADER_WORDS + slots);
    self.storage.words[at] = Header { object_type, slots }.encode();
    for slot in 0..slots {
        self.storage.words[at + HEADER_WORDS + slot] = Value::NIL.bits();
    }
    Value::object(at).expect("heap index exceeds the 61-bit encoding")
}
```

Allocation is a bump: take the next free words, with no free list and no search.
That is a gift from the copying collector, because reclaiming space by
abandoning a whole region means the space that remains is always contiguous.

The slots are initialised to `nil` rather than left as whatever was there. That
is a real cost, paid on every allocation, and it buys protection against a
specific sequence: a mutation allocates an object, ends before filling every
slot, and the next collection traces whatever words happened to be lying in
those slots. One `resize` is cheaper than that class of bug, which would look
like memory corruption and be nothing of the sort.

## A region that never moves

One part of the heap is exempt from everything in this chapter. The first words
hold the **static area**, which holds objects the collector copies verbatim and
never relocates, so a reference into it is a constant.

It exists because `nil` has to be a symbol *and* a Rust compile-time constant,
which looks impossible for a heap object and is not. The reasoning is
[The trouble with nil](../part-2-reading-and-running/11-the-trouble-with-nil.md);
what matters here is that the heap has two regions and the collector knows where
the boundary is.

## Growth, and a bill arriving from chapter 4

Chapter 4 chose lifetime branding and noted a cost: collection can only happen
between mutations. Here is where that cost becomes an API.

Allocation happens inside a mutation and collection cannot, so when the heap is
full in the middle of a mutation it cannot collect and has to grow. Which means
allocation can never fail for want of space, and a limit cannot be enforced
where it is reached. What exists instead is a request, and as first written
it compared the size of the heap with a fixed *soft limit*. This is the code
of that step; today's, in `heap.rs`, is shown in *Where the line is now*:

<!-- historical -->
```rust
pub fn wants_collection(&self) -> bool {
    self.storage.words.len() > self.storage.soft_limit
}
```

The driver checked it *between* mutations and collected if it said yes, so a
mutation that allocated heavily simply overshot and asked for a collection
afterwards. That is still the shape, but both halves have changed since: the
line the request compares with moves, and the heap answers the request itself
at the end of every mutation. *Where the line is now*, below, tells both.

That ought to be affordable, for a reason established two chapters ago. Rule 4
forbids long mutations, because the evaluator must return control to the browser
promptly, so one evaluator step per mutation would mean the overshoot is bounded
by whatever a single step can allocate.

The conditional in that sentence is where the argument fails.

## When the bound is not a bound

Rule 4 constrains how long the VM may run without returning. It does not
constrain how much a caller puts inside one `mutate`. And the REPL, written
three chapters later, evaluates an entire line in one mutation: not one step,
one line. The bound depended on a convention that nothing enforced, and the
first caller to come along broke it without noticing.

We found this by typing a minus sign:

```
quokka> (defun fact (n) (if (= n 0) 1 (* n (fact (- n 1)))))
FACT
quokka> (fact -1)
```

`(fact -1)` never reaches `(= n 0)`. Because the `*` is still waiting for its
arguments it is not a **tail call**, a distinction
[Functions and scope](../part-2-reading-and-running/10-functions-and-scope.md)
is about, so every level of the recursion keeps its frames. Collection cannot
help even in principle, because every one of those frames is reachable and none
of them is garbage.

Nineteen seconds later it stopped, having reached 2.3 GB of memory. Nothing
crashed: the step budget eventually ran out and reported itself, in a message
that read like a stutter, "bad the evaluator: ran out of budget". But a mistyped
sign had taken the process to two and a third gigabytes, and in a browser, where
linear memory stops at 4 GiB and the tab goes with it, the same typo would be
fatal rather than untidy.

## A soft limit needs a hard one behind it

The repair is small, and the principle is the part to keep: growing past a
*request* is reasonable, and growing until the operating system intervenes is
not. So there is a second limit, some multiple of the first, past which
allocation stops being possible at all:

```rust
fn alloc(&mut self, words: usize) -> usize {
    let at = self.words.len();
    ...
    self.note_growth(words);
    self.words.resize(at + words, 0);
    at
}
...
/// Set the flag if `words` more would pass the hard limit.
fn note_growth(&mut self, words: usize) {
    if self.words.len() + words - self.dynamic_start > self.hard_limit {
        self.exhausted = true;
    }
}
```

The first version made the test inline, against the whole length of the heap.
It moved into `note_growth` when a code review in November 2026 (#85) found
that a cons, which is not allocated through this function, had never been
counted, so a program that only consed never met the limit; `cons` calls
`note_growth` too now. And it subtracts `dynamic_start` because counting the
static area of chapter 11 against a limit that only collection can relieve
made a small limit unreachable from the start
([The trouble with nil](../part-2-reading-and-running/11-the-trouble-with-nil.md)
tells that one).

Note what it does *not* do, which is refuse. The allocation still happens, and a
flag is set instead.

That looks like a fudge and is a deliberate trade. Refusing would mean every
allocator returning a `Result`, and every caller, the reader building a list and
the evaluator pushing a frame, handling a failure it cannot do anything about
locally. The flag puts the decision in the one place that can act on it: the
evaluator checks it before each step. When this chapter was written it halted
there. Now, the first time, it signals a condition the program can handle,
which *Where the line is now* tells.

The overshoot is therefore one step's worth of words, perhaps a few dozen,
rather than a multiple of the heap. That is a claim, so there is a test:

```rust
assert!(heap.used_words() < limit + 64);
```

The result, with the same typo:

| | before | after |
| --- | --- | --- |
| time | 19.24 s | 0.88 s |
| memory | 2,315,288,576 bytes | 104,660,992 bytes |

Two smaller repairs went with it. The default step budget was 50,000,000, which
is far too many for an interactive line and is what allowed nineteen seconds of
silence; it is 5,000,000 now. And running out of heap or budget had been
reported as `BadSyntax`, the error for faulty code, because there was nothing
better; both became errors of their own, `HeapExhausted` and
`BudgetExhausted`, and they say so. We wrote then that phase 3 would make
them Lisp conditions, since Common Lisp has `storage-condition` for the
first of them. That was half right. A full heap is a `storage-condition`
now, though it came after phase 4 (#159), not in phase 3, as *Where the line
is now* tells below. Running out of budget is still not a condition: the
budget is the host declining to wait any longer, and a program that could
catch it could catch the thing meant to stop it
([Errors you can catch](../part-2-reading-and-running/20-errors-you-can-catch.md)
says why).

The system is also still usable afterwards. The REPL collects, which now works
because whatever filled the heap became unreachable the moment the computation
stopped, and carries on. An error that leaves the system unusable is only
marginally better than a crash.

## What this says about the first argument

The original reasoning was not careless. Rule 4 is real, one step per mutation
*is* the intended shape, and the two constraints really do agree. What it missed
is that agreement between two rules is not enforcement of either: a bound that
depends on how callers choose to use an API is not a bound, but a hope with a
justification attached. The giveaway, in hindsight, is that nothing in the code
said "one step per mutation". It was a sentence in a design discussion, and
sentences do not fail the build.

In the browser the ceiling is not theoretical either way. WebAssembly linear
memory stops at 4 GiB, and browsers cap it lower, which is why this chapter
mentions it twice.

## The same mistake twice

Chapter 1 described a constant that compiled on a 64-bit machine and was a
compile error on wasm32, because `usize` is 32 bits there. The fix was to notice
that the limit described an *encoding*, not a machine. It happened again, in
this chapter's code, to a different constant:

```rust
pub const MAX_OBJECT_SLOTS: usize = (1 << (64 - HEADER_LEN_SHIFT)) - 1;
```

Identical shape, identical error, caught by the same CI job. The second time is
more interesting than the first, because it says this is not an accident but a
category: a constant describing a width in a file format must not be typed as
`usize`, because `usize` means different things on different targets and a file
format must not. Twice is a pattern, and a third time would be worth a lint
rather than vigilance.

## Where the line is now

The soft limit had a cliff, and a code review in November 2026 found it
(#85). A collection frees garbage; it cannot free what is alive. So a world
whose live data was larger than the soft limit was past it again straight
after collecting, and asked again at the end of the very next mutation: a
full copy of the heap for every slice, each freeing almost nothing. Measured
with a soft limit of four million words, the same loop took half a second
with 3.5 million words alive and 23.7 seconds with 4.5 million.

The cure is the ordinary one for a copying collector, which *The Garbage
Collection Handbook* (Jones, Hosking and Moss, 2012) describes under sizing
the heap: after each collection, ask again only when the heap has grown to
twice what survived. A collection's work is proportional to what is alive,
and now it buys at least that much allocation before the next one, so
collecting costs a constant amount per word allocated however large the world
grows. The soft limit stays as a floor, which is what a small world wants.
The request compares with that moving line, `trigger`:

```rust
pub fn wants_collection(&self) -> bool {
    self.used_words() > self.storage.trigger
}
```

and each collection sets the line again at its end:

```rust
// Twice what is alive, but never past seven eighths of the limit:
...
let limit = if self.storage.reserve_base != 0 {
    self.storage.reserve_base
} else {
    self.storage.hard_limit
};
self.storage.trigger = self
    .storage
    .soft_limit
    .max(live.saturating_mul(2).min(limit - limit / 8));
```

The cap at seven eighths came later. Without it a world that had grown close
to the hard limit would next be collected only beyond it, and so never,
however much it had let go of since. That mattered little while a full heap
ended the computation. It mattered once a program could be told and carry on.

Telling the program is the other change. Common Lisp has a condition for
running out of memory, `storage-condition`, and since the review after phase
4 (#159) the machine signals it. Signalling needs memory, and the heap has
just run out, so the first time an allocation passes the hard limit the heap
grants itself a **reserve**, an eighth more room, and the evaluator signals
the condition inside it. Running out of the reserve as well stops the
computation, as running out of the heap did before. A collection takes the
reserve back as soon as the world would fit under the old limit with the
whole reserve still to spare (#250), so a program that lets go of enough is
told again the next time. That is why the code above measures against the
limit as it was before the reserve.

The request is also no longer the driver's to answer. Leaving it to callers
made "collect between mutations" a rule in prose: the REPL remembered, the
code that installs the prelude did not, and three separate failures were a
mutation that filled the heap because nobody had collected since the last
one. Now `mutate` itself collects at its end when the heap wants it, the only
place a collection may happen, so every caller gets it.

## Where this leaves us

The heap can hold cons cells and headed objects, of eight kinds when this
chapter was written and of twenty-six now, a linear walk
can recover object boundaries exactly, and the type system knows which slots are
references. Every one of those is a precondition for the next chapter, which is
the one that uses them.
