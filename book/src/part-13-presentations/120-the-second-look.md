# The second look

> *Where this fits.* Chapter 114 found where a key at the Tower of Hanoi
> spent its time and brought it from 290 ms to about 17 ms in the browser,
> against a target of 4. Chapter 119 then added help while you type, which
> makes every listener entry do a little more. This chapter is the third
> round of the same speed work (#169): what the machine did on every step
> that it did not need to, and four places in Lisp where the same work was
> done again and again. It shows a technique that comes back throughout the
> system, keeping an answer until what it was worked out from changes, and
> how to find where to use it.

*Status: done, issue #169. Natively, a key at the puzzle 12.1 ms → 8.3 ms
and a form at the listener 13.3 ms → 9.7 ms. In the browser, warm, a key
about 14 ms of the world's time and a listener form about 13 ms; the
targets are 4 and 30. These are still the latest measurements in
milliseconds; chapter 121 ends with them beside today's step counts.*

## Measuring first

We measured the way chapter 114 did, with two tests in `crates/quokka-wasm`
that press the arrow keys at the puzzle four hundred times and enter four
hundred forms at the listener. Run natively they gave a key 12.1 ms and a
form 13.3 ms. The Lisp profiler (the `step-profile` feature, which notes the
running function every 1,009 steps) said a key took about 271,000 steps of
the machine. Dividing one by the other gives about 45 ns a step, which is
slow: a simple bytecode machine runs a step in a few nanoseconds. So there
were two things to work on, the number of steps and the price of each, and
the two need different tools. Steps are counted by the step benchmark and
the Lisp profiler; the price of a step is seen only by a sampling profiler
on the machine itself, macOS's `sample`.

## What every step did

`sample` showed the step loop, `step_here`, and the slot read,
`Mutation::slot`, as the two hottest functions, and the instruction decoder
third. Reading `step_here` explained it. To fetch the next instruction,
every step read the running function from its register, read the function's
code slot, read its length slot, and then read the instruction's bytes out
of the code object, checking the code object's header first:

```rust
let f = self.mc.register(Register::Function);
let code = self.mc.slot(f, function::CODE);
let length = self.mc.slot(f, function::CODE_LENGTH).as_fixnum().unwrap_or(0) as usize;
let at = self.mc.pc();
let decoded = match code::decode_in_heap(self.mc, code, length, at) {
```

Each of those slot reads checks that the object has a header, that the slot
is in range and that it holds values, which is right, since nothing else
stops a bad slot read from reading past the object. But the answers are the
same from one step to the next for as long as the function runs, which is
for most steps: a call changes the running function, an `ADD` or a `JMP`
does not. Fetching a constant had the same shape, reading the constants
slot and that vector's header every time.

The standard answer is an **inline cache**: keep the answer, and the key it
was found for, and look again only when the key changes. Deutsch and
Schiffman's Smalltalk-80 kept one at each call site for method lookup
(chapter 101 uses the idea for generic functions); here it is one cache in
the machine for the instruction fetch. The machine (`Vm` in
`crates/quokka-vm/src/vm.rs`) now has a field `fetch` that holds the
function it is for, where its code lies in the heap, the code's length,
and its constants vector with its length:

```rust
fn fetch(&mut self) -> Fetch<'h> {
    let f = self.mc.register(Register::Function);
    if f.bits() != self.fetch.function {
        self.fetch = self.find_fetch(f);
    }
    self.fetch
}
```

A cache is only correct if nothing it remembers can change behind its back,
and the question to ask here is whether an object can move while the cache
holds its place. In Quokka it cannot. The collector copies objects
(Cheney's algorithm, chapter 6), so a function's place does change, but
only in a collection, and a collection happens only between two mutations
(`Heap::mutate` collects when the closure it runs has returned). A `Vm`
lives inside one mutation, for one slice, and is made afresh for the next.
And a function's code and constants never change after it is made. So the
cache needs no invalidation at all. The code says so, where someone tempted
to keep the `Vm` across mutations will read it.

The instructions are now decoded from the words the cache found, through a
new `Mutation::bytes_in_words`, which reads bytes between two word indices
with no header check. We also marked the slot reads `#[inline]`, which the
compiler had declined to do by itself. Together these took about 13% off
both tests, and a step now costs about 40 ns.

## A frame drawn again for one word

The Lisp profile was flat, as chapter 114 left it, but one subtree stood
out: drawing the tile's frame again took 28% of a key. The frame is the
title and the command bar's buttons (chapter 112), and it is drawn again
only when its *cache value* changes, the title and each command's state.
The puzzle's title counts the moves, "Tower of Hanoi · move 3 of 15", so it
changes on every key, and the whole frame was made again: a text record, a
button record for each command, each with its closure, and then
reconciliation (chapter 111) to compare the fresh records with the old ones
and find that only the title's text differed.

The cache value already says what changed. When the frame is the one the
two default methods draw, and the old and new values name the same commands
under the same labels, the only things that can have changed are the title
and whether each command applies, so `%redisplay-frame` now changes those
in place (`%refresh-frame` in `lisp/library/ui-commands.lisp`). Whether a
viewer's frame is drawn by the defaults alone is asked of
`compute-applicable-methods` once per class, and the answer kept until the
dispatch epoch moves (chapter 74), as `%printed-plainly-p` does for
structures.

Our first version only handled a changed title, and the benchmark did not
move. Printing what one key sent showed why: the test pressed Right and
then Left from the first move, so the Back button changed between
applicable and not on every key, and every key took the long way. The
second version also changes a button's state in place. That one change
took a quarter off a key. The benchmark was showing the worst case, and it
was right to: a person who steps back and forth at the start of the puzzle
would have had it.

In the cache value each command's state is four items: its name, its
label, whether it applies, and the reason its `:when` test left when that
test signalled (nil when the test was simply false). It was three items
when we wrote `%refresh-frame`, and a fourth came when the buttons learned
to say why they do not apply (#302, chapters 112 and 124). The walks over the states
went on stepping three at a time. With one command on the bar nothing
showed, since there was no second state to misread. The puzzle has two,
Back and Forward, and the walk took Back's reason, usually nil, for the
name of the next command, found no button keyed by it, and gave up on the
fast path: from #302 until we noticed it while reviewing the command line
(#310), every key at the puzzle drew its frame again and reconciled it. And
where the fast path did run, a button that stopped applying was given its
new state but not its new hover text. The walks now step four items, and a
button changed in place is given its `:why` with its `:enabled`
(`%set-button-why`), made only when its state or its reason changed, since
the sentence is a `format` and Back goes on not applying for many keys
running. A test
with two bar commands holds both (`a_frame_with_two_bar_commands_changes_in_place`).
The test that should have caught it, `a_key_changes_the_frame_in_place`,
looked for new button records in what the page was sent; reconciliation
kept the old ones, so the long way and the short one looked the same from
the page.

Two smaller things came out of the same profile. The fast path first
recognised the title record with `typep`, which looks the class up by name
each time; it now looks only at the records' properties. And the function
that finds which function drew a record (chapter 112) called a second
function for every frame of the stack it walked to turn a name into a
symbol, where most names already are symbols.

## The listener's three repeats

The listener's profile turned up three more costs, two of them our own
recent work.

The first was chapter 119's. Every new entry is a Lisp editor, and a Lisp
editor announces its syntax, which `editor-syntax` works out by walking the
readtable: a twentieth of a round trip, to compute the same answer every
time. It is now kept with the readtable it came from and a token,
`%readtable-changes`, that every function changing a readtable replaces with
a fresh cons. A fresh cons rather than a counter, for the reason chapter 74
gave for the dispatch epoch: a counter would make two rebuilt worlds differ
by how many changes each had seen.

The second was older, and grew with use. When the flush (chapter 96) sends
a new record, it says which sibling the record goes before, and to find
that it looked for the record among its parent's children with `position`,
from the front. The listener puts each new entry just above its input,
which is at the end, so every round trip cost a little more than the last,
and four hundred entries in the search had become 7% of a round trip.
Looking from the end (`%child-place`) makes it one comparison in the usual
case.

The third was `revappend`, the function under `reverse`, at 8.6% of the
steps on its own. It called `endp` on each element, and `endp` is a library
function (chapter 63 made it check its argument), so every element was a
call:

```lisp
(defun revappend (list tail)
  (if (consp list)
      (revappend (cdr list) (cons (car list) tail))
      (progn (endp list) tail)))
```

`consp` is an instruction, and `endp` is now called once, at the end, where
it still signals for a dotted list. The message writer, which joins the
pieces of a message two by two, also reversed its list after every pass; it
now joins each pass in the other direction instead.

## What did it cost?

Rust: the fetch cache, `raw_words` and `bytes_in_words` in the heap, and
`decode_window` shared by both decoders. Lisp: `%default-frame-p`,
`%refresh-frame` and its three helpers, the readtable token in five places,
`%child-place`, `revappend`, and the joiner. Two tests hold the frame to its fast path:
`a_frame_with_two_bar_commands_changes_in_place` asks `%refresh-frame`
itself whether it changed the frame in place, and
`a_key_changes_the_frame_in_place` checks what a key at the puzzle sends
the page.

The frame's fast path has a condition a program can defeat without meaning
to: a viewer class with its own `display-viewer-frame` or
`viewer-frame-cache-value` method takes the long way on every change,
correctly but at the old price. That is the right default, since we cannot
know what such a method draws, but it is a cost a person will not see.

## What is still missing?

Three of the phase's targets are still missed. A key at the puzzle has not
been measured in milliseconds since this round, and its last figure, about
14 ms, is above 4. On the step benchmark of 4 December 2026 the generic
call costs 132 steps and `make-instance` 641, both above theirs. Chapter
121 ends with the phase's figures beside their targets.

At the end of this round a key cost 205,000 steps and a listener round
trip 238,000, from 271,000 and 299,000. The browser was slower than native
by a little under a half, so a key was still about three and a half times
its target. The profile of a key was
mostly the drawing itself: the puzzle's picture is made again on every key,
a dozen shapes and their presentations, and then reconciled. We saw two
things that would cut that, and both have been built since. One was
reconciliation that matches records by what they show and not only by
their place: when a disk moved from one peg to another, the records after
it shifted, and at the end of this round they were removed and sent again
rather than kept. Chapter 121 matches them by what they show. The other was
CLIM's `updating-output`, which lets a program say that a part of its
output depends only on some values and need not be drawn again while they
are the same; chapter 130 built it in phase 6. The generic call (133
steps, target 100) and `make-instance` (626, target 500) were not worked on
in this round.
