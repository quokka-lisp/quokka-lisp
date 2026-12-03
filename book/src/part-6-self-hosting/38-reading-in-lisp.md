# Reading, in Lisp

> **Where this fits.** Chapter 8 built the reader in Rust: text in, lists and
> symbols out. Chapter 36 gave Quokka packages, and with them a gap. The Rust
> reader knows nothing of `*package*`, so it cannot read `geometry::area`, and
> every symbol it makes lands in one flat table. This chapter writes the reader
> again, in Lisp, in the tier-1 library. It brings two pieces of Common Lisp
> with it, **streams** and **readtables**, and one test that only makes sense
> for a system rebuilding itself: the new reader must read Quokka's own source
> exactly as the old one did. What it unlocks is step D, `eval` and `load`, where
> the Lisp reader starts reading programs, and through that the fixpoint.

*Status: done, issue #45. Since step D (chapter 40) a built image reads
everything with it. The cold build reads the library with the Rust reader,
since nothing else can run before the library is loaded; the warm rebuild
(step E, chapter 41) reads the whole system with this one. Chapters 48 to 70
filled in what it first left out, and the last section says where.*

## Why write a reader twice

The Rust reader works. It has read every line of Quokka since chapter 8. Three
things are wrong with keeping it.

It cannot learn packages without the Rust side learning them. Packages are Lisp
objects (chapter 36), so a Rust reader that resolved `cl:car` would have to
call into Lisp halfway through reading a token, or Rust would need its own copy
of the package tables.

It cannot be changed by a program. Common Lisp lets a program teach the reader
new syntax, as the next sections show, and a reader in Rust is fixed when
Quokka is compiled.

And rule 1. Rust provides the machine; anything a user could want to change
belongs in Lisp, and the reader is the standard example of something users
change.

The Rust reader is not deleted. The bootstrap still needs it, because something
has to read the prelude before any Lisp can run. What changes is who reads
*after* the bootstrap.

## Two decisions

Two choices had to be made before writing anything, and both were ours.

### Where does `read` get its characters?

In Common Lisp, from a **stream**: an object that hands out characters one at a
time and remembers how far it has got. `read-from-string` makes a stream over a
string and reads from that. Streams were planned for tier 2, alongside files
and CLOS, and #42 asked whether tier 1 should have them at all.

Three answers were possible. With no streams yet, the reader would take a
string and an index, which is less code now, but `read`'s argument list changes
for every caller when streams arrive. With minimal streams, a string input
stream is a Lisp structure holding a string, a position and an end, with the
standard functions over it: `read-char`, `peek-char`, `unread-char`,
`make-string-input-stream`, `with-input-from-string`. Full streams need generic
functions, which are CLOS, which is tier 2.

Minimal streams won. They cost about forty lines of Lisp, and every function
already has its final name and arguments, so when tier 2 makes streams generic,
callers do not change. Output streams came with the printer (chapter 39).

### How does the reader decide what a character means?

The Rust reader is a `match` on the next character: `(` reads a list, `"` a
string, `'` a quotation. Common Lisp instead puts that decision in a table, the
**readtable**, which maps characters to **reader macro** functions, and the
reader calls the function it finds. `(` is not built into the reader. It is a
function in the readtable that reads a list. A program can add its own:

```lisp
(set-macro-character #\[
  (lambda (stream char) (cons 'bracket (read-delimited-list #\] stream t))))
```

After that, `[1 2 3]` reads as `(BRACKET 1 2 3)`.

`#` is a **dispatching** macro character: it reads one more character and looks
*that* up in a second table. So `#\a` is a character, `#'f` a function, `#(1 2)`
a vector, and a program can add `#?` with `set-dispatch-macro-character`.

The choice was between building the readtable now and writing a fixed `cond`
now with readtables later. The readtable cost about sixty more lines, and doing
it later would have meant rewriting the reader's dispatch and every macro
character with it. It went in now.

## The algorithm

CLHS section 2.2 describes reading as a loop over characters. With the
readtable in place it is short enough to quote nearly whole:

```lisp
(defun %read (stream eof-error-p eof-value)
  (let ((char (%skip-whitespace stream)))
    (if (null char)
        (%end-of-file eof-error-p eof-value)
        (let ((found (%read-maybe-nothing stream char)))
          (if found (car found) (%read stream eof-error-p eof-value))))))
...
(defun %read-maybe-nothing (stream char)
  (let ((entry (gethash char (%readtable-macros (%the-readtable *readtable*)))))
    (if entry
        (multiple-value-list (funcall (car entry) stream char))
        (list (%read-token stream char)))))
```

The interesting line is `multiple-value-list`. A reader macro may return **no
values at all**, and that is how a comment works. `;` is a reader macro that
skips to the end of the line and returns `(values)`, nothing. The reader sees
an empty list and goes round again, so a comment is not a special case in the
reader but a macro character whose function produces nothing.

Everything that is not whitespace or a macro character begins a **token**, a
run of characters up to the next whitespace or *terminating* macro character.
`)` is terminating, so `foo)` is the token `foo` followed by a close. `#` is
not, so `a#b` is one token. A token then becomes a number if it looks like one
and a symbol otherwise.

## Tokens, case and packages

Collecting a token does three jobs at once, character by character. It handles
**case**, upcasing unescaped letters so that `foo`, `Foo` and `FOO` are one
symbol, which Common Lisp calls the readtable case `:upcase`, the default. It
handles **escapes**: `\` makes the next character literal and `|...|` a whole
run, so `|Mixed Case|` keeps its case and its space. An escaped character is
never upcased, never a package marker, and stops the token being a number, so
`|12|` is a symbol. And it records the position of every unescaped **colon**.

The colons decide where the symbol comes from:

| written | means | found by |
| --- | --- | --- |
| `foo` | in the current package | `(intern "FOO" *package*)` |
| `:foo` | a keyword | `(intern "FOO" "KEYWORD")` |
| `pkg:foo` | external in `PKG`, or an error | `find-symbol`, and its status must be `:external` |
| `pkg::foo` | in `PKG`, internal or not | `(intern "FOO" "PKG")` |
| `a:b:c` | an error | |

This is the whole reason the reader moved. Every case calls a package function
from chapter 36, and they are Lisp functions, so a Lisp reader calls them like
any other.

A package marker the reader cannot follow is an error of a particular kind.
SBCL signals a condition that is a `reader-error`, since the text could not
be read, and a `package-error` too, since the trouble is a package, and its
message names both the symbol and the package: "The symbol "INSIDE" is not
external in the RPE-INSIDE package." Quokka signals the same pair, a
`%reader-package-error`, with SBCL's three messages: a package that does
not exist, a symbol that is not in the package, and one that is there but
not external. The first version said only "that symbol is not external in
its package", which left the person to work out which symbol and which
package, and a missing symbol got the same words as an internal one; the
review after phase 5 found it (#243), and `tests/lisp/reader-packages.lisp`
now holds Quokka to SBCL's answers.

`reader.lisp` comes *before* `packages.lisp` in the library, because
`packages.lisp` must be the last file the Rust reader reads: its last form
adopts every system symbol into a package. That works because a compiled call
to `intern` looks the function up when it runs, not when it is compiled.

## Numbers it would not read

When this reader was written, Quokka had no ratios or floats; they were to
come with steps L and M. The Rust reader read `1.5` as a *symbol* named `1.5`,
which worked then and would quietly have meant something else once floats
existed. So the Lisp reader refused instead. It recognised the syntax of a
ratio (`1/2`) or a float (`1.5`, `.5`, `1e5`, `2d0`) from CLHS 2.3.1 and
signalled an error. Tokens that only *look* numeric, such as `1+`, `e5` and
`1.2.3`, are not numbers by the standard's rules and read as symbols. SBCL
reads floats, so no SBCL baseline could check a refusal, and a Quokka test,
`the_lisp_reader_refuses_ratios_and_floats`, did it instead.

The refusals went as the numbers came. Floats read since chapter 48 and
ratios since chapter 70, which reads `2/4` as 1/2. The test went with them:
it is `the_lisp_reader_reads_ratios_and_floats` (`differential.rs`), which
checks that each syntax reads as a number and that the look-alikes above
still read as symbols.

## Backquote, and the oracle that is not SBCL

Backquote has a constraint that nothing else in the reader has. The Rust reader
expands a template *while reading* (chapter 15):

```
`(a ,b ,@c)   reads as   (cons 'a (cons b (append c 'nil)))
```

Step F is the fixpoint (chapter 34). The compiler, read by the Lisp reader and
compiled, must produce exactly the bytes it produced when the Rust reader read
it. If the Lisp reader expanded backquote any other way, even into equivalent
code, the bytes would differ and the fixpoint would fail with nothing actually
wrong. So `%quasiquote` in `reader.lisp` is `reader.rs::quasiquote` rule for
rule.

SBCL cannot check this. It reads backquote into its own internal forms, so its
answer is right for SBCL and useless as a baseline. The oracle here is the Rust
reader. One test reads the prelude, the compiler and the whole library with
both readers, and compares every form, printed:

```rust
#[test]
fn the_lisp_reader_reads_the_system_as_the_rust_reader_does() {
```

That is every top-level form Quokka is built from, including every backquote,
string, character and comment in the system. It passed on its first run, and it
stays as a standing test, the first piece of the fixpoint to exist.

## What the tests found

The SBCL differential file, `reader.lisp`, had eighty-eight forms when this
step went in. On the first run it found three things.

The first was an argument-order bug: `a\bc` read as `AcB`. The escape case was
written as

```lisp
(%collect-token stream (read-char stream nil nil)
                (cons (read-char stream) chars) ...)
```

and Lisp evaluates arguments left to right, so the first `read-char`, meant to
fetch the character *after* the escaped one, ran first and took the escaped
character. The fix reads the escaped character into a variable before the call.
It is an easy bug to write in any language with side effects in arguments, and
a reader is mostly side effects.

The second was where reading stops. `(read-from-string "a b")` returns the
symbol and a position, and SBCL says 2, because a top-level `read` consumes one
whitespace character after the object while a `read` called by a reader macro
in the middle of an object does not, which is what its `recursive-p` argument
is for. SBCL also reads `::foo` as the keyword `:FOO`, which the first version
refused.

The third was a difference that was the Rust reader's rather than this one's.
The test `(eq (read-from-string "cl-user::foo") 'foo)` was false in Quokka and
true in SBCL. The `'foo` in the test file was read by the *Rust* reader, which
finds the system symbol `FOO`, and the build had already put that one in the
`QUOKKA` package. The Lisp reader, asked for `CL-USER::FOO`, correctly made a
new symbol. Both readers were doing what they were written to do. Until step D,
the file is read by one reader and its strings by the other, so a test that
compares their symbols compares two packages. The test now reads both sides
from strings.

## What it cost

The step took 74 lines of Rust, for six primitives. Five are for characters: `char-code`,
`code-char`, `char-upcase`, `char-downcase` and `alpha-char-p`. The reader
cannot classify a character or upcase a token without them. Which characters
have case, and which are letters, are questions Unicode answers with tables,
and Rust's standard library already carries those tables. In Lisp they would be
kilobytes of data in every image, undoing part of what chapter 37 saved.
`upper-case-p`, `digit-char-p` and the rest are Lisp, built from these.

`char-upcase` follows CLHS 13.1.4.3: a character has case only if it and its
partner map to each other one to one. Unicode upcases `ß` to "SS", two
characters, so in Common Lisp `ß` has no case.

The sixth primitive is `%constant-string`. A string literal read by the Rust
reader is a constant string, immutable (#26) and packed (#44). One read by the
Lisp reader has to be the same, or code read by the Lisp reader would have
literals a program could modify. The primitive makes a constant copy, and the
string reader macro calls it.

The Lisp went into `lisp/library/reader.lisp`, about half of it comments.
**The image** grew from 254 KB to 306 KB. That is the reader's code, its
readtable and its symbols.

## What was not here

When this chapter was written, it listed what the reader left out. Most of
it has been built since, and each item below says where; two pieces of `#`
and one keyword are not built.

- The system did not read with it yet. The REPL, the image and the test
  harness read source with the Rust reader, and switching them was step D,
  which chapter 40 made.
- Readtable case other than `:upcase`, `*read-base*`, `*read-suppress*`, and
  `set-syntax-from-char`; whitespace and the two escapes were fixed rather
  than in the table. `*read-suppress*` came with chapter 50 and `*read-base*`
  with chapter 52. Chapter 58 brought the readtable case,
  `set-syntax-from-char`, and a syntax table, reached through one function,
  that holds the type of every character a program has changed.
- Most of `#`: `#.`, `#+`/`#-`, `#b`/`#o`/`#x`, `#c`, `#p`, `#*`, `#n=`.
  `#.`, `#+` and `#-` came with chapter 50, `#b`, `#o`, `#x` and `#r` with
  bignums (chapter 47), `#*` with bit vectors (chapter 55), and `#n=` with
  labels (chapter 60). `#S` came in chapter 58, and has meant a structure
  since there were structures (chapter 61). `#c` and `#p` are not built,
  because Quokka has no complex numbers and no pathnames: reading either is a
  `reader-error`.
- Ratios and floats, refused until steps L and M. Floats read since chapter
  48 and ratios since chapter 70, as the section on numbers above tells.
- `read-from-string`'s `:preserve-whitespace` and `with-input-from-string`'s
  `:index`. Chapter 58 brought `read-preserving-whitespace` and
  `:preserve-whitespace`. `:index` is not built: `with-input-from-string`
  takes `:start` and `:end`, and refuses `:index` as an unknown keyword.
- Condition types. Errors were signalled as simple errors, not as
  `reader-error` or `end-of-file`. The differential format compared only that
  an error happened when this chapter was written, so no test noticed; it has
  compared the condition type since 25 November 2026 (chapter 12), and
  chapter 58 gave the reader both conditions.
- Nested backquote, which we believed neither reader handled correctly. The
  Lisp reader copies the Rust reader's behaviour here on purpose, for the
  fixpoint. The belief was wrong: expanding the inner backquote first gives
  the right answer, and chapter 15 tells how we found that and what each
  nested form gives against SBCL. What both readers do lack is an error for a
  comma nested deeper than its backquotes. `` `(a ,,x) ``, one backquote and
  two commas, is a `reader-error` in SBCL; both Quokka readers accept it,
  leave a comma's marker in the code, and fail only when the code runs, with
  an undefined function named after the marker.

---

**References.** CLHS chapter 2, *Syntax*: 2.1.4 for character syntax types, 2.2
for the reader algorithm, 2.3 for tokens and potential numbers, 2.4 for the
standard macro characters. CLHS chapter 21, *Streams*, and chapter 23, *Reader*,
for the functions. Steele, *Common Lisp the Language*, 2nd edition, chapter 22,
for the reader with its history. Bawden, "Quasiquotation in Lisp" (1999), for
backquote.
