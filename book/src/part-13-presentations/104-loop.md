# LOOP

> *Where this fits.* Tier 1 ended with every operator a compiler and a
> self-hosting library need (Part VI), and phases 3 and 4 built objects,
> conditions, processes and a screen on top. None of that needed `loop`,
> and the compiler is forbidden it (rule 5). But every book a newcomer
> follows uses it on its first pages, and so do all three of our own
> tutorials. This chapter brings in `loop`, ported from the implementation
> SBCL uses, and says what porting cost.

*Status: done, issue #146, step C of phase 5; the checks of #261 after phase 6.*

## A macro that is a small compiler

`loop` reads like English and expands into a `tagbody`:

```lisp
(loop for x in '(1 2 3 4 5 6)
      when (evenp x) collect x into evens
      finally (return evens))
```

Each clause adds variables to bind, forms to run before the first
iteration, a test that ends the loop, steps to take between iterations, or
code for the body, and the macro has to assemble them into one form in
which every variable is bound once, every test runs in the right order, and
`collect` appends to a list without walking it each time. CLHS 6.1 needs
some thirty pages for it. The expander is a parser and a code generator,
which is to say a small compiler written as a macro.

We considered writing our own. A small `loop` covering `for`, `collect`,
`while` and `do` would have taken a day and been easy to read, and every
corner it left out would have been met by a newcomer following a book,
one at a time, as an error about a keyword that should exist. The other
choice was to port the implementation that SBCL's own `loop` descends
from: the LOOP written at MIT in the early 1980s and revised at Symbolics,
which nearly every Common Lisp still uses in some form. It is complete, its
behaviour is SBCL's by construction, and its licence allows copying and
changing it as long as the notices of MIT and Symbolics stay with it.
Rule 8 asks for exactly that kind of licence. We chose the port.

## Porting it

Homebrew's SBCL installs its sources, so we started from
`src/code/loop.lisp` of SBCL 2.6.10: about 2,000 lines, of which most are
the parser and the clause handlers, and a few dozen are SBCL's own. The
port is the same file with those few dozen lines changed, each change named
at the top of `lisp/library/loop.lisp`.

SBCL compiles itself with a cross-compiler, so its macros are defined with
`sb-xc:defmacro`; ours are plain `defmacro`. It asks its compiler for type
information in its internal representation, as in `(csubtypep ctype
(specifier-type 'float))`; we ask `subtypep`, which the type algebra of
chapter 72 answers. It allocates a collection's head cell on the stack
when the debug policy allows, and we allocate it on the heap. Its
`minimize` and `maximize` start from an infinity when the type has one, and
Quokka has no infinities (chapter 48), so for floats the port keeps a flag,
as SBCL itself does for any type without one. And a few clauses have
special expansions that call into SBCL's compiler, such as iterating over
`(reverse list)` without consing the reversed list; those fall back to the
general expansion, which gives the same answers.

Two things came up only when the world was built. The macro that expands
destructuring assignments used `load-time-value` to make one temporary
symbol for all expansions, and Quokka's `load-time-value` evaluates its
form while it expands, with `eval`, which is defined in a file loaded
after this one; the symbol is now kept in a variable. And a warning about
a constant of the wrong type, as in `(loop for x float from 0.5 to 2 by
0.5 ...)` where 2 is not a float, was written with `~@<...~:@>`, a
pretty-printer block that our `format` does not have yet; the warning is
plain text now, and says the same as SBCL's.

The build helped with the first. When a library form failed, the message
said "prelude form 25 failed", for any of forty files; it now names the
file, `loop.lisp, form 25`.

## The checks SBCL leaves to its compiler

A newcomer who writes `(loop for i from 0 to 10 by 0 collect i)` gets a
`type-error` from SBCL. Our port gave them a loop that never ended and
filled the heap with zeros: the review after phase 5 (#211) watched it
reach 3.8 GB before it was killed. The two systems were running the same
macro, so the difference was not in `loop` at all.

SBCL's `loop` never checks the step. It binds it to a variable and
declares that variable's type, a positive real, and the expansion of the
loop above begins like this:

```lisp
(let ((i 0) (#:step0 0))
  (declare (type (and number (real (0))) #:step0)
           (type (and real number) i))
  ...)
```

A [declaration](../glossary.md#declaration) is a statement about the
program, and CLHS lets an implementation ignore all of them except
`special`. SBCL instead treats a type declaration as an assertion: in safe
code it checks the value every time the variable is bound or assigned. So
the binding of `#:step0` to 0 fails, and so does `(loop for i of-type float
from 1 ...)`, where `i` is declared a float and bound to the integer 1. The
same check catches a variable declared `(integer 0 5)` as it steps to 6.
Quokka's compiler checks no declaration, so in our world the declarations
were there and nothing read them. CLHS calls a value of the wrong type in a
declared variable undefined, so neither answer is wrong, but SBCL's is the
kind one.

We considered making every type declaration an assertion, as SBCL does.
That would change the cost and behaviour of every `let` in every program,
and it is a decision for the whole system that this fix did not need. So
`loop` checks its own variables, at the points where SBCL's compiler would.
While it expands, it keeps a list, `%loop-checked-variables`, of the
variables to check:

1. The step, when it is not a constant, and the function given to `by` in
   `for x in list by f`. Each is checked once, when it is bound.
2. A variable the program gave a type with `of-type` or a type keyword,
   such as `fixnum`. It is checked when it is bound and after every
   assignment, before the end test that follows.
3. The limit of such a variable, `to n`, which is checked once.

A constant step of the right kind, `by 3`, is not a variable, and an
untyped loop has no listed variables, so the loops in the library and in the
tutorials cost what they did. A constant step that is not positive, `by 0`,
already made the port warn as it expanded, as SBCL warns; it now becomes a
variable like any other step and fails its check.

A variable is checked against the declaration `loop` made for it, not
against the type the program wrote. This matters for `(loop with x of-type
(integer 1 5) ...)` with no starting value: `loop` binds `x` to 0, and to
keep that legal it widens the declaration with the type of 0, `(or bit
(integer 1 5))`. SBCL checks the widened type, and so do we. Measuring it
showed that the widening is only as narrow as `type-of`: ours answered
`(integer 0 4611686018427387903)` for 0, which let any non-negative fixnum
through `for x of-type (integer 1 5) in '(1 6)`, where SBCL signals. Our
`type-of` now gives SBCL's answers for an integer: `bit` for 0 and 1, and
`(integer 4611686018427387904)` for a bignum above the fixnums.

Since CLHS leaves these cases undefined, `tests/lisp/loop.lisp` does not
hold them: every file there tests only what the standard defines. They are
a Rust test, `loop_checks_its_step_and_its_typed_variables`, with
twenty-two forms, each answering as SBCL does.

## What it bought

`loop` works as SBCL's does: every clause of CLHS 6.1, the hash table and
package paths, destructuring, `of-type`, `named`, `loop-finish`, and the
errors a malformed loop must report at expansion time.
`tests/lisp/loop.lisp` holds sixty forms to SBCL's answers. ansi-test's
loop tests had been counted as needing a deferred feature, and so had
every other test that used `loop` anywhere, even in a helper. With `loop`,
and the pieces of chapter 105, ansi-test passes 16,660 of 18,480 tests,
from 12,568 of 17,739 (the suite defines 741 tests through macros written
with `loop`, which are now counted).

That run also showed 110 plain failures and 473 tests that ran out of
their steps, where the run before had none. None of them is a test that
used to pass. They are the tests that `loop` had kept from running, and
the faults they find are elsewhere: `format`'s `~E` given an integer, a
`defgeneric` with a method for every standard class that stops at the
first class Quokka lacks, `most-positive-fixnum` defined with `defvar`.
Most of the timeouts draw tens of thousands of random numbers in one
form. The first version of the port made it worse: one `loop` expansion
cost about 185,000 steps, most of them in `subtypep`, which the port asks
where SBCL asks its compiler's type objects in a few steps. `subtypep` now
remembers its answers for specifiers made only of `COMMON-LISP` symbols,
numbers and characters, which no program may give another meaning (CLHS
11.1.2.1.2), so the answers never go stale; an expansion is about 40,000
steps. The rest is #204.

Never stale is not the same as never too many. A specifier can hold any
number, and a program that asked about `(integer 0 i)` for three thousand
values of `i` left three thousand answers in the table, kept for as long as
the world lived and saved with every snapshot of it; the review after
phase 5 (#211) measured it. The table of compound specifiers now has a
bound, `%standard-subtypes-limit`, 1,024 answers, and is emptied when it
reaches it (#264). SBCL bounds its type caches too, with a fixed number of
slots picked by a hash and each answer replaced when another needs its
slot. We kept the hash table, which hashes in Rust, over that layout, which
would hash in Lisp on every question, because a built world starts with an
empty table and a `loop` expansion adds a handful of answers: emptying a
table that size is rare, and costs only the questions asked again. That
cost turned out to be larger than we thought for one kind of question.
`make-array` asked five for an element type like `(unsigned-byte 37)`, and
an ansi-test that had passed only because earlier tests left those answers
in the table timed out; chapter 103 tells how it now answers them without
asking (#308).

## What did it cost?

No Rust. About 1,900 lines of Lisp that we did not write, which is the
largest single file of the library and the only one that came from
outside. Its names live in package `QUOKKA` with the rest of the library,
so its structure accessors with no prefix (`vars`, `prologue`,
`universe`) were checked against every name the library already defines.
The rebuild, which recompiles the world from its source (chapter 41),
reports `(:FORMS 2628 :REPLACED 1915)` with all of step C, and the fixpoint held: the compiler never uses
`loop`, so nothing it compiles changed.
