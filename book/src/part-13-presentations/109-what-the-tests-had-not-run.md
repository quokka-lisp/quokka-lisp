# What the tests had not run

> *Where this fits.* Chapter 49 set up ansi-test, the suite of some
> eighteen thousand tests that measures how much Common Lisp Quokka is, and
> its rule that a failing test is either a fault or *explained* by a
> feature deferred to a later tier. Phase 2's gate was "no plain failure".
> Chapters 107 and 108 built `loop`, `random` and the rest, which took them
> off the deferred list. This chapter is about what that turned up, and
> what an explanation can hide.

*Status: done, issue #204, after step C of phase 5.*

## An explanation is also a blind spot

ansi-test's own harness, and a great many of its tests, are written with
`loop`. When Quokka had no `loop`, every such test failed, and the runner
explained the failure: the test uses an operator on the deferred list. That
was true, and it was the right way to count. It also meant that nothing in
those tests was checked. A test of `format` that walked a list with `loop`
was counted as needing `loop`, whether or not `format` was right.

So when `loop` arrived, about two thousand tests ran for the first time,
and 110 of them failed outright, with 473 more running out of steps. None
had ever passed, so the ratchet (the committed list of passing tests that
no change may shrink) had nothing to say. The gate we had declared met
was met over the tests we could run.

## What they found

Most of the 110 were small faults, each in a part of the library that had
been finished months before and never looked at through these tests:

- `most-positive-fixnum` and `most-negative-fixnum` were defined with
  `defvar`, so `constantp` said no;
- `~v[` in `format` treated a `V` whose argument is nil as the number nil
  and chose no clause, where CLHS says a nil `V` is a parameter not given;
- `~:@C` printed a character as `prin1` does, where SBCL treats it as
  `~:C`;
- `(rationalize 1d20)` divided by zero, building an interval whose
  denominator was 2 to a negative power;
- a `define-setf-expander` body had no block named after the accessor, so
  `return-from` in it had nothing to return from;
- `documentation` found a `defvar`'s string only when the `defvar` was at
  the top level, because it read the recorded definition, and a test that
  put one inside `values` got nil.

The largest group, 62 tests, was one fault seen 62 times. The file that
checks the class precedence lists of the standard classes defines a single
generic function with a method for every standard class, and Quokka lacked
six of them: the stream classes it does not make yet, such as
`two-way-stream`. The definition stopped at the first missing one, which
came before all the condition classes, so every condition's test found no
method. Defining the six classes, with no instances, fixed all 62.

A few were not Quokka's to fix. `asin` of 1000 has a complex result, and
Quokka has no complex numbers; the library now says so in the words the
runner already recognises for that deferred feature. Two tests of `~F`
expect `"1.0"` where SBCL prints `"1."` in a field too narrow for both, and
Quokka prints what SBCL prints; they join the short list of tests SBCL
fails the same way. And one test of `loop` asks what a `for` variable holds
in `finally`, which the suite itself calls a problem in the standard;
SBCL's answer is ours, and the runner disables the note as it already did
for two others.

After these fixes one plain failure is left, `PRINT.ARRAY.2.21`: an empty
array of two dimensions, such as `(make-array '(0 2))`, printed readably.
`#2A()` reads back with dimensions (0 0), so the dimensions are lost, and
SBCL writes `#A((0 2) T)`, an extension of its own syntax that Quokka's
reader does not have yet. ansi-test now passes 16,772 of 18,481 tests.

## The timeouts

Most of the 481 timeouts are tests that draw tens of thousands of random
numbers in one form, or build a vector of every element type through a
helper written with `loop`, inside a budget of ten million steps. Part of
the cost was ours to remove, and chapters 107 and 108 tell that part: a
`loop` expansion from 185,000 steps to 40,000, a random number from 839
steps to 411, and a random float from 24,000 to 610. What remains is
ordinary arithmetic and allocation, measured in steps of a machine that
interprets bytecode, against a budget chosen for tests that do not loop
ten thousand times. Whether the budget or the machine should move is a
question for the speed work of phase 5, which has its own targets.

## What did it cost?

No Rust. About a hundred lines of fixes across the library and the
runner, and `~R` in words and Roman numerals, which `FORMAT.R.19` needed.
The lesson we took is the one this chapter's title says: a deferred feature
explains the tests that need it, and hides everything else those tests
would have checked. The count of explained failures is worth reading as a
list of what has not been tested yet.
