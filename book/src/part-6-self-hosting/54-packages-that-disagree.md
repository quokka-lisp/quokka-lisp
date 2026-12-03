# When two packages disagree

> *Where this fits.* Chapter 36 gave Quokka packages: named tables of
> symbols, so that two programs can each have a `FOO`, with external and
> internal symbols and packages that use others. It built what it called the
> useful core and left the rest for when something asked. ansi-test (chapter
> 49) asked: after chapters 52 and 53, the package functions were the
> biggest group of gaps left. This chapter adds the rest of chapter 11 of the
> standard: what happens when two symbols of one name meet, how a package
> says in advance which one wins, how a package is deleted or renamed, and
> how a program walks the symbols in one, and, from phase 6, how the
> system keeps a person from redefining the names it is made of.

*Status: done, issue #66. Step S of phase 2; the lock on the system's
names is issue #253, phase 6.*

## The missing operators

While running the tests we found that fifteen operators were still missing
from the library, especially `delete-package` (202 tests),
`package-used-by-list` (171) and `unuse-package` (170). Those three arrive together for a reason
that has nothing to do with what the tests check. Almost every package test
starts by cleaning up after the last one, with a helper from ansi-test's
auxiliary files:

```lisp
(defun safely-delete-package (package-designator)
  (let ((package (find-package package-designator)))
    (when package
      (let ((used-by (package-used-by-list package)))
        (dolist (using-package used-by)
          (unuse-package package using-package)))
      (delete-package package))))
```

So 85 tests needed exactly those three and nothing else, and none of them
could even begin before all three existed. Behind them were the operators
that remove things from packages (`unintern`, `unexport`), the ones that
deal with conflicts (`shadow`, `shadowing-import`, `import`), renaming, the
iteration macros (`do-symbols`, `do-external-symbols`, `do-all-symbols`,
`with-package-iterator`, `find-all-symbols`), and four options of
`defpackage`.

## What is a name conflict?

A symbol is **present** in a package when the package's own tables hold it,
and **accessible** when it is present or inherited from a package it uses.
The one rule the package system exists to keep is that a package never has
two different symbols of the same name accessible at once, since a name read
in that package would then mean two things.

Every operator that makes a symbol accessible can break the rule. Suppose
package `PS-A` exports `SHARED`, package `PS-B` exports a different
`SHARED`, and `PS-C` uses `PS-A`. If `PS-C` now uses `PS-B` as well, the
name `SHARED` in `PS-C` has two meanings. `import` can do the same, and so
can `export`, by making a symbol visible in every package that uses its own,
and even `unintern`, which we come to below. The standard asks each of
these to check first, and on a conflict to signal a **correctable** error, a
`package-error` with restarts that let the person at the keyboard choose
which symbol wins.

When this chapter was written Quokka had no restarts; they came with the
rest of the condition system in chapter 82. We could have skipped the check,
as chapter 36 did, and let the last symbol in win silently. We chose to
check, and to signal a plain `package-error` with the package left exactly
as it was. Since #204 (chapter 109) `import` offers SBCL's two ways on, leaving the symbol
out or importing it as a shadowing symbol; `use-package` and `export` still
signal the plain error, whose only way on is to abort. Each operator looks
at every symbol it would make accessible before it changes anything:

```lisp
(dolist (symbol (%external-symbols used))
  (multiple-value-bind (found status) (find-symbol (symbol-name symbol) user)
    (if (and status (not (eq found symbol))
             (not (member found (%package-shadowing user))))
        (%package-error user "using that package would make two symbols of one name accessible"))))
```

This is `use-package`'s check: for each external symbol of the package being
used, is a different symbol of the same name already accessible here?

## How does a package choose in advance?

The `(not (member found (%package-shadowing user)))` in that check is the
other half. Each package keeps a list of **shadowing symbols**, symbols it
has declared will win any conflict over their name. `(shadow "SHARED"
"PS-C")` makes a new `SHARED` present in `PS-C` and puts it on the list, and
after that `PS-C` can use `PS-B` without complaint: its own `SHARED` hides
both inherited ones. `shadowing-import` does the same with an existing
symbol from elsewhere, displacing whatever symbol of that name was present.
`defpackage` has options for both, `:shadow` and `:shadowing-import-from`,
and applies them before `:use`, whatever order they are written in, so that
the conflicts they are there to prevent never happen.

`unintern` is the surprising case. Taking a symbol away seems unable to make
two symbols accessible. But if the symbol was a shadowing symbol, it was
hiding something, and if it was hiding two different inherited symbols of
its name, removing it exposes the conflict it was put there to prevent. So
`unintern` checks too.

## Which packages use this one?

`package-used-by-list` asks the opposite question to `package-use-list`. We
proposed computing it by scanning every package's use list, which keeps
nothing extra in step and costs little when there are a handful of packages.
We chose to keep a second slot, `used-by`, as most implementations do, so
that the answer is a slot read. `use-package` and `unuse-package` now change
both lists, the user's `uses` and the used package's `used-by`, and nothing
else writes either.

## What happens to a deleted package?

Here the standard leaves room, and we followed SBCL. `delete-package` refuses a package another still uses, with
a `package-error`. Otherwise the package stops using its own, leaves the list
that `find-package` searches, and its name and nicknames are cleared, so
`package-name` of the object answers nil and deleting it again answers nil.
Each symbol whose home it was loses its home, and from then on prints with
`#:`, like a symbol that was never interned. The standard lets an
implementation do this and does not require it. We refuse to delete
`COMMON-LISP`, `KEYWORD` and `QUOKKA`, the packages the system itself lives
in; SBCL refuses the first two through a package lock. Quokka has only the
small part of a lock described at the end of this chapter, which guards the
system's names against being defined again and not its packages against
being deleted.

## How do you walk the symbols in a package?

Every iteration operator first makes a list of the symbols it will visit and
then walks the list. `do-symbols` is a `dolist`:

```lisp
(defmacro do-symbols ((var &optional (package '*package*) result) &body body)
  `(dolist (,var (%accessible-symbols ,package) ,result) ,@body))
```

Walking the hash tables directly would cons less, but a body that interned
or uninterned a symbol would then be changing a table in the middle of being
walked. The standard leaves that undefined; with a list made first, it is
harmless.

`with-package-iterator` is the odd one. Inside its body, `(next)` returns
four values for each symbol in turn, true, the symbol, its status and its
package, and nil at the end. The body may call `(next)` anywhere, as often
as it likes, so it cannot be a loop around the body. It is a local macro
(chapter 44's `macrolet`) whose expansion takes the next entry from a list
made at the start:

```lisp
(let ((,entries (%iterator-entries ,packages ',types)))
  (macrolet ((,name () (list '%iterator-step ',entries)))
    ,@body))
```

The keyword package needed care everywhere. Its symbols live in Rust's
system table and are keywords by their home (chapter 36), not in the
package's own hash tables, so every operator that lists a package's symbols
lists `KEYWORD`'s from that table instead.

## What did the measurement find?

The first ansi-test run after this step showed five package tests running
out of their step budget and two returning `:BAD`, all in the iteration
macros. The timeouts were ours. A package that uses `COMMON-LISP` inherits
978 symbols, and `%inherited-symbols` made sure each appeared once by
searching the list built so far with `member`, which is about half a million
comparisons for one `do-symbols`. An `eq` hash table, which chapter 52 had
just made able to hold any key, does the same in one lookup per symbol.

The two `:BAD`s were older than this step. Both tests put `(declare (special
x))` at the start of the loop body and expect the result form `x` to read
the special variable:

```lisp
(let ((x :good))
  (declare (special x))
  (let ((x :bad))
    (do-symbols (s "CL-TEST" x)
      (declare (special x)))))
```

`do-symbols` is a `dolist`, and `dolist`, `dotimes`, `do` and `do*`
(chapter 45) all put their body inside a `tagbody`, declarations included.
There a `declare` is only a call to the macro that expands to nil, so the
declaration said nothing, and the result form read the lexical `x`. The four
macros now lift a body's leading declarations onto the bindings they make,
where the compiler reads them and where they cover the result form too.

## What did it cost?

This step needed no Rust at all, only about 400 lines of Lisp in
`packages.lisp`, which also gained
`gentemp`, character names as string designators, and `defpackage`'s
`:import-from`, `:documentation` and `:size`. `tests/lisp/package-system.lisp`
checks the conflicts, shadowing, importing, uninterning, deleting, renaming
and iterating against SBCL, comparing names and statuses rather than
printing package objects, whose printed form the standard leaves to each
implementation.

Measured with steps Q and R, ansi-test went from 5,382 passing tests to
5,701 of 12,324. The packages group went from 55 passing to 225, and the
iteration group, after the fix to the loop macros above, from 81 to 95 with
none failing. Most of the 44 package tests that still fail make strings with
`make-array` and `:fill-pointer` or `:element-type`, which Quokka's vectors
did not have until the next chapter.

## A lock on the system's names

Most Lisp books begin with a few functions you write yourself: your own
`length`, your own `last`, your own `reverse`. Typed into Quokka as the
books write them, the first one ended the world. This is what the review
after phase 5 found (#253):

<!-- example -->
```lisp
(defun length (l) (if (null l) 0 (+ 1 (length (cdr l)))))
(+ 1 1)   ; a type-error: CDR wants a list
```

`length` is not only the reader's function. The library calls it, the
compiler calls it, the listener calls it to draw what you typed, and from
the moment the new definition was in place all of them called the one you
wrote, which takes only lists. Every later form failed, including the form
that would have put the old `length` back, so the world could not be
mended from inside. In the browser it was worse: the listener journals
every form it finishes (chapter 117), and a reload replayed the
definition. The `defun` above is a person's own `length`, the simple
version a beginner's book writes, and not the system's, which is in
`lisp/prelude.lisp` and takes any sequence. Typed into a world
today, it is refused, as the rest of this section tells, and `(+ 1 1)`
after it is 2.

SBCL refuses the same form. Each of its packages can be *locked*, and the
standard ones are; defining, or even binding, a symbol that belongs to a
locked package signals an error of type `package-error`, with a `continue`
restart for someone who really means it. We had three ways to go. Full
package locks as SBCL has them, a lock on each package and a check
wherever a package could change, including the compiler, would have been
the complete answer and a large one. A warning alone would have printed a
line and left the world broken. We chose the third, the small core of a
lock: a person's defining form that names one of the system's symbols is
refused, and the `continue` restart defines it anyway.

A symbol is the system's when its home package is `COMMON-LISP`, or when
it is external in one of Quokka's own packages, such as `QUOKKA-UI`. The
forms checked are the ones that replace what a name means: `defun`,
`defmacro`, `defgeneric`, `deftype`, `defclass`, `defstruct`,
`define-condition`, `defconstant`, and the forms that define a compiler
macro, a `setf` expander or a symbol macro. A method is not refused,
because adding a method to `print-object` for your own class is what that
generic function is for.

The check is a function that `eval` calls before it evaluates a defining
form, and only while `eval` is recording a person's definitions
(chapter 84):

```lisp
(defun %check-system-name (form)
  (multiple-value-bind (kind name) (%definition-key form)
    (when (member kind %locked-kinds)
      (let ((symbol (if (and (consp name) (eq (car name) 'setf) (consp (cdr name)))
                        (cadr name)
                        name)))
        (when (and (symbolp symbol) (%system-symbol-p symbol)
                   (not (and (eq kind :generic-function)
                             (or (fboundp symbol) (%special-operator-p symbol)))))
          (restart-case (error 'symbol-package-locked-error
                               :package (symbol-package symbol) :symbol symbol :kind kind)
            (continue ()
              :report "Define it anyway."
              nil)))))))
```

The exception for `defgeneric` is SBCL's order of checks. `defgeneric`
already refuses, with a `program-error`, a name that is a special operator
or that has an ordinary function, and SBCL says that before it looks at the
lock; and `defgeneric` of a generic function that exists, such as
`print-object`, gives no name a new meaning, so SBCL lets it through.

Putting the check in `eval` keeps it away from everything else. The cold build
compiles the library without `eval`, and the warm rebuild, which defines
`length` too, evaluates its files with recording turned off, so neither
meets the check, and the compiler is not changed, so the fixpoint, our
check that the compiler compiles itself into the same code generation
after generation (chapter 42), is not touched. The condition's name is
SBCL's, `symbol-package-locked-error`, so a program that handles one
handles the other.

A reload does not ask the person again. In the browser the debugger takes
its answers from the listener as lines, and the listener journals the lines
a form read with the form (chapter 117), so replaying the form gives the
debugger the answer it was given the first time.

What the small core leaves open is anything that is not a defining form:
`(setf (symbol-function 'length) ...)` still replaces `length` without a
word, as do a `defun` inside a function body and a program's own macro that
expands into a `defun` without a `progn`. These are deliberate acts more
than slips, and full locks could be built on this later. The check also
makes true what `subtypep` (chapter 72) assumes when it remembers an
answer without ever checking it again: that a type specifier made only of `COMMON-LISP` symbols
can never change its meaning, since `(deftype cdr () 'integer)` is now
refused (#264).

## What is still missing?

Less is missing than when this chapter was first written, though not as
little as we had thought. Restarts exist (chapter 82), and a conflict in
`import` offers SBCL's two (#204), but a conflict in `use-package` or
`export` still offers none, where SBCL lets the person keep the old symbol
or take the new one (#314). Conditions became objects with slots in chapter 79,
and `package-error` has CLHS's `package` slot. The reader's package errors
and the check on defining forms above fill it, but every error the package
functions in `packages.lisp` signal goes through one helper that still uses
the library's own form, a type, a message and data:

```lisp
(defun %package-error (package message)
  (error 'package-error message package))
```

So the package is the condition's data and the slot is never filled:
`package-error-package` of any of these errors signals an `unbound-slot`,
where SBCL returns the package (#313). There are no full package locks, only the
check on defining forms above, and no nicknames local to a package, an
extension SBCL and others share but the standard does not have.

---

**References.** The Common Lisp HyperSpec, chapter 11 (*Packages*), and
11.1.1.2.5 (*Prevention of Name Conflicts in Packages*) in particular. Guy
Steele, *Common Lisp the Language*, 2nd edition, 1990, chapter 11, whose
account of the package system the standard follows.
