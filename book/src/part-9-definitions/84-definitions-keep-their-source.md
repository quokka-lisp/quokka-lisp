# Definitions keep their source

> *Where this fits.* Everything so far has treated a definition as
> something that happens: `defun` compiles a function, installs it, and is
> gone. That was enough while every line of Quokka lived in a file. Phase 3
> is building towards a debugger in which a person fixes a function from
> inside an error, and for that the world has to know what the function's
> definition said. This chapter makes a world remember its definitions: the
> form, the text it was written as, where it came from, and what it
> replaced. It is the first layer of the environment's *database of
> definitions* (#126), which later chapters build the browser, the inspector
> and the history on.

*Status: done, issue #55. Phase 3, step C, sub-step 1. Cross-reference and
recompilation, the next sub-steps, are chapter 85's; the system's own
definitions are recorded since chapter 118; commits, the history viewer and
rolling back are chapter 138's.*

## What a world forgot

Type a function into a Quokka world:

```lisp
(defun sq (x) (* x x))
```

The world compiles it, installs the result as `sq`'s function, and prints
`SQ`. Until this step, that was all that was left of it: bytecode and a
table of constants. Nothing could show you the definition again, and
`function-lambda-expression`, Common Lisp's way of asking a function what
it was made from, always answered that it did not know. The standard allows
that answer, and SBCL gives it too for compiled code, because SBCL expects
its source to be in files, which it can find again from a recorded file
name and position.

A Quokka world is meant to be different. `docs/design.md` decided, on #126,
that a running world is the truth and files are where it is written: you
work inside the world, and the world writes your definitions out to files
when you commit them. For that the world has to keep them, and keep them as
text, because a file written back must say exactly what you wrote, comments
and all, and the reader throws comments away.

## A definition is an object

A definition is now an instance of a class, `definition`, with its kind
and name, its form, its text, the file and position it came from, the
package it was read in, the object it made, and the definitions it
replaced:

```lisp
(defun sq (x) (* x x))
(find-definition 'sq)                     ; #<DEFINITION :FUNCTION SQ>
(definition-text (find-definition 'sq))   ; "(defun sq (x) (* x x))"
```

These names are Quokka's, not Common Lisp's, so they are exported from a
package of Quokka's own, `QUOKKA-DEBUG`, which `CL-USER` does not use: from
there they are written `quokka-debug:find-definition`. In this step they
lived in the internal package `QUOKKA`, and were written with two colons.
The frames of chapter 86 brought `QUOKKA-DEBUG`, and the review after
phase 4 (chapters 101 to 103) moved the definitions there to join them.

The world keeps them in one table, keyed by kind and name, since a symbol
can name a function, a variable and a class at once. A method's name is
its generic function's name, its qualifiers and its specializers, so the
two methods of one generic function are two definitions.

We considered keeping the source on the function object itself, as a new
slot. That would have meant Rust, a change to the image format and to the
verifier, and it would have covered only functions, where a world defines
classes, variables and macros too. A function already carries the name it
was compiled under, for the disassembler, so the one piece of Rust is a
primitive that lets Lisp read it, and a function finds its definition by
that name:

```lisp
(function-lambda-expression #'sq)          ; (LAMBDA (X) (BLOCK SQ (* X X))), T, SQ
```

The `block` is the one `defun` puts its body in, so that `return-from sq`
works; without it, as our first version left it, the expression compiled
into a function that failed where the original returned.

`function-lambda-expression` answers only if the function is still the one
the definition made; a function installed some other way has no definition
to speak for it.

## Where definitions are recorded

A definition is recorded where a top-level form is evaluated, which is
three places: `load`, reading a file form by form; the host's
read-eval-print loop, reading what a person typed; and `eval`, given a
defining form by a program. The first two have the text the form was read
from. `eval` has only the form, so a definition made by `eval` keeps its
form and no text.

Which forms define what is a table, from `defun` (a function) and
`defmacro` (a macro) to `defpackage` (a package). Common Lisp's operators
were the whole table until the environment had defining operators of its
own; `define-viewer`, `define-command` and their relatives are in it since
chapter 139, which tells how their absence was found. A program's own `def...` macro is not in it: there is no telling from a name
what, if anything, a macro defines.

The world's own definitions, the library and the compiler, are not
recorded this way. The cold build loads them with the Rust reader, not
with `load`, and the warm rebuild turns recording off. In this step we left
them out altogether. Recording them would have put the 850 KB of the
library's and the compiler's source into every image, and as strings of a
word per character, since a string cut from a file was a writable one, that
was several times the image's own 1.9 MB, before anything used it. We
expected the environment to read the system's files in when it needed to
browse them. Chapter 118 chose the opposite, and says why: a world in a
browser has no files beside it. Both builds now note where each form of a
system file begins and ends, and record each system definition's text in a
table of its own.

A top-level `progn` is taken apart, as `compile-file` takes it apart (CLHS
3.2.3.1), and each defining form inside it is a definition of its own, with
its form and no text, since its text is part of the `progn`'s. Chapter 85
tells why that matters.

## Which comments belong to a definition

Cutting a definition's text out of a file sounds simple: take the
characters from the end of the previous form to the end of this one. Our
first version did that, and a file's opening comment came out as part of
its first definition. #126 had decided the rule already: the comments
directly above a definition, with no blank line between, are its own, and
a file's opening comments belong to its package. So the text now starts
after the last blank line above the form.

The other end has the opposite problem. A comment at the end of a
definition's last line, as in

```lisp
(defvar *counter* 0)   ; how many we have seen
```

belongs to that definition, and the reader stops reading at the closing
parenthesis, before it. The text now runs on to the end of a comment that
ends the line, and the next definition's text starts after it. Two forms on
one line, which a person typing at the prompt often writes, broke the first
version of that rule, and a test caught it: the second form's text started
at the next line, after its own end.

The review of this step found that cutting text was costly for what it
was: `load` cut the text of every form it read, defining or not, and a file
of a few hundred `setq`s loaded at half the speed. The place a form was read
from is now passed along, and its text is cut only once the form is known to
define something. It also found that a file with Windows line ends, a
return before each newline, broke the blank-line rule, since a line holding
only a return did not look blank. One thing the rule does not do, we left:
the host loop is handed one typed line at a time, so a comment typed on the
line above a definition is not part of it.

The rule was first written for line comments only, and the review after
phase 5 found what that missed (#267). A `#|...|#` block
comment directly above a definition was taken for the start of the form, so
it joined the text even with a blank line between, and one at the end of a
definition's last line went to the next definition. A block comment is now
a comment like any other: its own above a definition when no blank line
comes between, however many lines it takes, and the previous definition's
when it begins on that one's last line. The scanner follows nested block
comments as the reader does. The other miss was a form the reader skipped:

```lisp
#-quokka (defun helper () (sbcl-only))
(defun helper () (portable))
```

`read` passes over the first form and returns the second, so the second's
text began at `#-quokka`. Only reading knows where a skipped form ends, so
when a line starts with `#+` or `#-` the scanner asks the reader to read
that much again (`%skipped-form-end`, with `#.` turned off so nothing runs
twice); if the reader returns no object, the form was skipped, and the
comments above it and the one ending its line go with it.

## Versions

Evaluating `defun sq` again replaces the definition, and the new one keeps
the old one as a version, newest first:

```lisp
(defun sq (x) (* x x x))
(length (definition-versions (find-definition 'sq)))   ; 1
```

A form evaluated again exactly as it was, the same form with the same
text, as when a file is loaded twice, is no new version: the definition is
replaced and its versions stay as they were. A definition marked stale
(chapter 85) is the exception, since its code no longer means what its
form says, and what it was is worth keeping. The first version kept a
version on every evaluation, and the review after phase 4 measured each
reload of a small `defun` adding 5 KB to the world for good (#185).

#126 gives definitions a history with commits and a way back. This step
built only the list. Commits, the history viewer and the way back came in
phase 7 (chapter 138), and a commit keeps no copies: it keeps the
definition objects that were current, which this list already keeps alive.
Versions are kept for ever, as #126 decided: only pruning
history, which asks first, drops them, and pruning is not built either. A
program that evaluates changing defining forms in a loop grows the table
without bound.

## What did it cost?

The Rust is one primitive, `%function-name`, which reads the name a
compiled function was assembled under, through a closure to the function
it holds. The rest is Lisp: a new library file, `definitions.lisp`, and a
few lines in `eval`, `load` and the host loop. The test is in Rust, since
SBCL answers nil to `function-lambda-expression` and so cannot be the
oracle.

## What is still missing?

At the end of this step the history #126 describes was missing: a commit
that names a set of versions, a viewer that lists them, a way back to one,
and pruning. Chapter 138 built the first three; pruning is still missing.

At the end of this step the world also knew its definitions but not how
they depend on each other. A macro is expanded when the functions that use
it are compiled, so redefining it left them with the old expansion, and the
world could not tell which they were. Chapter 85 has the compiler record
what each definition calls and which macros it expands, and recompiles a
definition from its kept form.
