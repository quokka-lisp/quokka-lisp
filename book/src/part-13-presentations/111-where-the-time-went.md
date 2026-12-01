# Where the time went

> *Where this fits.* Chapter 109 got the Tower of Hanoi on the screen, and
> its last section measured it: a key at the puzzle took about 290 ms in the
> browser, against a target of 4 ms that the speed work of phase 5 (#169)
> had set. This chapter is that speed work's first round: how we found
> where the time went, and what we changed in Lisp and in the machine.

*Status: two rounds done, issue #169. A form at the listener now costs
about 14 ms of the world's time in the browser, inside its target of 30; a
key at the puzzle about 17 ms, against a target of 4.*

## Two ways to measure

We had two measures, and needed both. The step benchmark (#169's standing
test) counts steps of the machine for forms such as a generic call or
`make-instance`. A step count is exact and needs no quiet computer, so it
is the right measure for a change to Lisp code: if a form takes fewer
steps, the change helped, wherever it runs. But a count cannot say how long
a step takes, and that turned out to matter as much.

For the machine itself we used a sampling profiler, macOS's `sample`,
which stops a running program a thousand times a second and records which
function it was in. Run on `quokka` while it redrew the picture in a loop,
it showed half of all the time in two small functions that check a slot
access. Neither measure would have found what the other found.

To keep the picture in view, the benchmark gained four forms: a record
accessor, one `draw-rectangle*`, a frame's redraw, and a redraw of a
picture like the puzzle's, which cost 389,711 steps.

## What the steps were spent on

Timing the pieces of a redraw one at a time gave a list in which nothing
was large and everything was slow. A few were plain mistakes:

1. `vector-push-extend` took 63 µs a push into a vector with room to
   spare, because it asked `array-dimension`, which copied the list of
   dimensions, and `fill-pointer`, which compared array kinds with `eql`.
   `eql` is a function of the library, a call, where `eq` is one
   instruction, and on small integers the two agree. Every `add-record`
   paid this. It is now 14 µs.
2. `%coordinate` of a ratio took 0.55 ms. Turning the ratio 3/4 into a
   double went through the exact algorithm with a sticky bit that chapter
   70 describes, built for numbers of any size. When numerator and
   denominator are both below 2^53 each is exactly a double, and one IEEE
   division of the two is correctly rounded, so that is now the first case.
   Ratio arithmetic itself went through `gcd` and `truncate`, general
   functions with `&rest` arguments, and now uses Euclid's algorithm on
   fixnums directly.
3. `types.lisp` had redefined the primitive `%bignump` as a Lisp function
   built on a three-argument `<=`, so that every test of whether a number
   was a bignum, all through the numeric code, was a library call.
4. Finding the function that drew a record (chapter 96) walked the stack
   with `member` once per frame, and `member` parses its keyword arguments
   on every call.

Others were the cost of CLOS, which chapter 74 had already started to cut.
An accessor that is the only applicable method now gets an effective
method that reads the slot by its place, checking only that the instance's
wrapper is the class's current one; this is the optimised accessor of PCL.
A setf accessor dispatches on its object alone, so the inline cache serves
it, and went from 630 steps to 169. `make-instance` of a class whose
initialization is all standard now runs a *constructor*: a function made
once per class that fills the slot vector from a plan, which is PCL's
"ctor"; a text record went from 4,894 steps to 1,738.

And some were our own protocol. Each event was read by the full Lisp
reader, under `with-standard-io-syntax`, and each batch of messages written
by the full printer, though both carry only numbers, strings, keywords and
lists. Each now has a small reader or writer of its own. A frame worked
out its commands on every event; the list is now kept per class until a
command is defined.

## A step that cost too much

The profiler's answer was about the machine. Three things stood out.

The release build was optimised for size, `opt-level = "s"`, with a
comment that the machine was "meant to be comprehensible, not fast yet".
Optimising for speed instead made everything 15 to 20% faster and the
browser's payload 19% larger, 354 KB beside a world of 3 MB. We chose speed.

Every call popped its arguments into a fresh Rust `Vec`, so every call
paid for `malloc` and `free`. Up to eight arguments now go into an array on
the Rust stack.

And every slot read decoded the object's whole header first, matching its
type byte against every kind of object, to answer one question: are this
object's slots values or raw words? The answer is whether the type byte is
below 64. The check is still made on every access, since rule 10 says no
input may panic the machine, but on the header word as it is, and the full
decoding is left for the access that fails. The machine also fetched each
instruction one byte at a time, each byte a checked slot read; it now
checks the code object once and copies the bytes.

Together these took a generic call from 11 µs natively to about 5, with
the same number of steps.

## A cache the fixpoint caught

One change was wrong in a way only the fixpoint could see. The shortcut
past the second `make-instance` dispatch needs to know whether a program
has added a method of its own, and the first version answered by keeping a
copy of the generic function's methods as they were when the file loaded.
The fixpoint, our check that a world rebuilt from its own source is the
same world word for word, generation after generation (chapter 42),
failed: the third generation was three words larger than the second. Bisecting
the changes, one group of files at a time with a script that built three
generations, found the copy. In a warm rebuild the file loads into a world
that already has every method, the one for condition classes included,
which `conditions.lisp` defines later; the copy kept the previous world's
method alive, with its gensyms, whose names grow with each generation. The
methods are now found by their specializers, right after they are defined,
as the initialization functions' already were.

## A profiler for Lisp

After the first round we had no tool that answered the obvious question:
which Lisp functions are the steps spent in? The native profiler cannot
say, because to it every Lisp function is the same loop in `step_here`.
So the machine gained one, behind a cargo feature (`step-profile`) that no
ordinary build turns on. Every 1,009 steps (a prime, so that a loop of a
round number of steps is not caught at the same place each time) it notes
the running function and every function on the stack below it; the first
count is a function's *self* time and the second its *inclusive* time.
Two ignored tests in `crates/quokka-wasm` drive the listener and the
puzzle and print the table.

Its first report was a lesson in reading a profile. Compiling took 44% of
the time, which made no sense for a form like `(+ 1 2)`; the samples came
from building the world at the start of the test, and the counts had to be
cleared once the setup was done. The second report was honest, and showed
that most of a key's steps were generic function calls on output records:
the platform's own code asked a record its parent, its identity, whether it
was on the page, a thousand times a key, on a dozen record classes in turn.
The inline cache of chapter 74 looks at two classes, so nearly every call
took the long path. Those slots are now read by their place, after one
look at the wrapper to check that the place holds the slot, and the
function that dispatches on one argument keys its cache on the class
itself. Smaller things followed from the same table: a frame's records
named no drawing function and walked all sixty-four frames looking for
one; `mapcan` had no fast path for one list; a command's key names were
built as strings on every key. The puzzle's redraw went from 188,185 steps
to 103,271.

The browser measurements of the first round were also too pessimistic. A
page runs its wasm first at a quick tier and recompiles it later, and the
world builds a class's constructor the first time it makes one; measured
after a few dozen keys, a form at the listener took 14 ms and not 90.

## What did it cost?

Rust: a fast path in `slot_at`, `raw_bytes` for fetching instructions, and
`Popped` for arguments, about sixty lines, and the release profile. Lisp:
constructors and accessor effective methods in CLOS, single-position
dispatch, the event reader and message writer, and the fixes above. Calls
that take the long way through dispatch, a function with two dispatched
arguments or one called with many classes, cost 13 to 18 more steps than
before, which we accepted.

The page now spends about 17 ms of the world's time on a key at the puzzle,
four times the target, and about 14 ms on a form at the listener, half its
target. The profile of a key is flat: no function takes more than a tenth
of it. What is left is the cost of a step itself, about 45 ns natively,
and the number of records a redraw makes; `docs/design.md` names CLIM's
`updating-output`, which skips a part whose inputs have not changed, as the
way to make fewer.
