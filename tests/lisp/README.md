# Differential tests

Each `.lisp` file is ordinary Common Lisp. The same file runs on Quokka
interpreted, Quokka compiled (in the image `boot::build_image` makes, and again
in one that has rebuilt itself), each natively and under wasmtime, and on SBCL —
and all of them must produce the same output. The compiled runs read every form
with the image's Lisp reader and print with its Lisp printer (#47); the
interpreted run uses the Rust ones. **Tier 1** files use the library, which the
interpreter never learns, so they have no interpreted run and take their
baseline from SBCL. The [developer manual](../../docs/manual.md) has the
commands.

Three different comparisons share one file:

- **Quokka against SBCL** catches *we implemented Lisp wrong*. Semantics.
- **Quokka native against Quokka wasm32** catches *the VM behaves differently
  depending on where it runs*. Portability.
- **Quokka interpreted against Quokka compiled** catches *the compiler and the
  interpreter disagree* (#38). In the compiled run, each form is compiled and
  then run before the next is read, and a form that fails to compile counts as
  `!! error` — a deliberately malformed form errs at compile time compiled and
  at run time interpreted, and either way it is an error.

## Format

One line per top-level form:

```text
=> 42          the form's value, printed as the reader would want it back
!! type-error  the form signalled, and what kind of condition
!! error       it signalled one with no standard type of its own
```

An error is its condition type and nothing more. Quokka says "the function
NOPE is undefined", SBCL says something else with a restart list, and the text
will never agree; the *type* does, and since #103 it is compared: until then
every error was `!! error`, and Quokka failing for the wrong reason agreed
with SBCL signalling the condition a test was written for. The types printed
are the ones CLHS names (`condition::REPORTED` in Rust, the same list in
`scripts/oracle.lisp`); a `simple-error`, or a type a program made up, is
plain `!! error`. This catches the case that matters,
which is one implementation signalling where the other does not.

The `.expected` files hold that output. They are the baseline the Rust test
compares against, and the SBCL job in CI checks them independently — so a
disagreement surfaces as a failing build rather than as nothing at all.

## Running them

```
cargo test -p quokka-bootstrap --test differential          # Quokka, native
CARGO_TARGET_WASM32_WASIP1_RUNNER="wasmtime --dir=. --dir=$PWD" \
  cargo test -p quokka-bootstrap --test differential --target wasm32-wasip1
./scripts/oracle.sh                                  # SBCL, needs sbcl installed
target/debug/quokka bootstrap --run tests/lisp/arithmetic.lisp # regenerate a baseline
```

`scripts/check.sh` runs all of them it can and says which it skipped.

## What may not go in a test file

These kinds of form would disagree for reasons that are nobody's fault:

- **Anything needing a bignum, in a tier-0 file.** The interpreter has no
  bignums, so `(* 2432902008176640000 21)` is an error there and an answer in
  SBCL. Tier-1 files run compiled, where bignums exist since #16, and
  `bignums.lisp` is about nothing else.
- **A float SBCL would make a single-float** (#17). Quokka's only float is
  the double; SBCL reads `1.5` as a 32-bit single-float and makes one from
  integers alone, as in `(sqrt 2)` or `(float 1)`. A file about floats
  starts with `(setf *read-default-float-format* 'double-float)`, after
  which SBCL reads unmarked floats as doubles too, and gives every float
  function a double argument. And no complex results — `(sqrt -1)` is a
  number in SBCL and an error in Quokka — and no transcendental result
  (`sin`, `exp`, `log` …) printed in full: maths libraries differ in the last
  bit, so print it rounded, `(format nil "~,10F" x)`. `floats.lisp` does all
  of this.
- **Printing a function.** SBCL prints `#<FUNCTION (LAMBDA (X)) {1001A2B3}>`,
  with an address. Nothing will ever match that.
- **Anything the standard leaves unspecified.** `(eq 1 1)` is the trap: the
  standard says `eq` on numbers is implementation-dependent, SBCL happens to
  answer `T`, and Quokka happens to agree. A test asserting it would pass for
  the wrong reason and would be testing an accident rather than a rule.
- **Binding or redefining a `COMMON-LISP` symbol.** A specific and non-obvious
  case of the above. `(flet ((car (x) ...)) ...)` is undefined behaviour under
  CLHS 11.1.2.1.2, and SBCL enforces it with a package lock. Quokka refuses
  only a top-level defining form (#253) and allows a binding, so the two
  disagree for a reason that is the test's fault. Use a name of your own;
  this file caught it the hard way. `scripts/check-cl-names.lisp` refuses
  such a file. The exceptions are a `let` of a standard special variable,
  such as `*package*` or `*print-base*`, which the standard expects programs
  to bind, and `package-locks.lisp`, whose subject is the refusal.

- **Modifying a literal.** `(setf (aref "abc" 0) #\z)` is undefined under
  CLHS 3.7.1. Quokka makes source literals read-only and signals a
  `type-error`; SBCL's interpreter lets the write through. Both conform, and
  the disagreement is the standard's, not either implementation's. Use
  `(copy-seq "abc")` when a test needs a string it can write to. The refusal
  itself is tested in `crates/quokka-bootstrap/src/boot.rs`, where behaviour the
  oracle cannot adjudicate belongs. See issue #26.

Adding a file means adding a line to `crates/quokka-bootstrap/tests/differential.rs`
— `differential_cases!` for tier 0, `tier1_cases!` for tier 1;
`scripts/check-differential.sh` fails if one is left out. A tier-1 baseline
comes from SBCL: `sbcl --script scripts/oracle.lisp tests/lisp/NAME.lisp >
tests/lisp/NAME.expected` — from the SBCL that `scripts/sbcl.pin` names, which
is the one CI checks the baselines with.
