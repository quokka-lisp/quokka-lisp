# LOOP

> *Where this fits.* Tier 1 ended with every operator a compiler and a
> self-hosting library need (Part VI), and phases 3 and 4 built objects,
> conditions, processes and a screen on top. None of that needed `loop`,
> and the compiler is forbidden it (rule 5). But every book a newcomer
> follows uses it on its first pages, and so do all three of our own
> tutorials. This chapter brings in `loop`, ported from the implementation
> SBCL uses, and says what porting cost.

*Status: done, issue #146, step C of phase 5.*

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

## What did it cost?

No Rust. About 1,900 lines of Lisp that we did not write, which is the
largest single file of the library and the only one that came from
outside. Its names live in package `QUOKKA` with the rest of the library,
so its structure accessors with no prefix (`vars`, `prologue`,
`universe`) were checked against every name the library already defines.
The rebuild, which recompiles the world from its source (chapter 41),
reports `(:FORMS 2628 :REPLACED 1915)` with all of step C, and the fixpoint held: the compiler never uses
`loop`, so nothing it compiles changed.
