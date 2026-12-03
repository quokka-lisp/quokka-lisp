# Who uses what

> *Where this fits.* Chapter 84 made a world keep its definitions: their
> forms, their text, and the versions they replaced. This chapter has the
> world keep how they depend on each other, which functions a definition
> calls and which macros it expanded, so that it can say who uses a name and
> what a changed macro has left out of date, and then recompile those
> definitions from the forms it kept. It finishes phase 3's step C; the
> debugger of step F, and the environment's inspector after it, ask these
> questions.

*Status: done, issue #55. Phase 3, step C, sub-steps 2 and 3.*

## A macro changes and its callers do not

Here is a macro and a function that uses it:

```lisp
(defmacro bump (x) `(+ ,x 1))
(defun next (n) (bump n))
(next 1)                        ; 2
```

Now change the macro:

```lisp
(defmacro bump (x) `(+ ,x 100))
(next 1)                        ; still 2
```

`next` still adds one. A macro is not called when `next` runs; it was
expanded when `next` was compiled, and `next`'s code holds the old
expansion. Every Lisp behaves like this, and in a file-based workflow the
answer is to reload the files, which recompiles everything. In a world that
is the truth, as #126 decided Quokka's is, there may be no file to reload,
and reloading everything to fix one function is a poor answer anyway. The
world has the form of `next` (chapter 84); what it lacked was the knowledge
that `next` expanded `bump`.

## The compiler takes notes

The compiler already passes the two places that matter. When it compiles a
call of a global function, it emits an instruction that fetches the
function from the symbol at run time, and when it meets a global macro, it
expands it. Both now note the name, if someone asked, and so does a third
place, added later for the warnings below: reading a variable that no
binding around it supplies.

```lisp
(defun %note-reference (kind name)
  (if %references
      (if (eq kind ':macro)
          (if (member name (car %references))
              nil
              (rplaca %references (cons name (car %references))))
          (if (eq kind ':variable)
              (if (member name (cdr (cdr %references)))
                  nil
                  (rplacd (cdr %references) (cons name (cdr (cdr %references)))))
              (if (member name (car (cdr %references)))
                  nil
                  (rplaca (cdr %references) (cons name (car (cdr %references)))))))
      nil))
```

`%references` is a global of the compiler, like the rest of its state,
because the compiler is tier-0 Lisp, which has no special variables. `eval`
sets it around a defining form to two fresh conses, `(cons nil (cons nil
nil))`, whose three places, `(macros calls . variables)`, hold the macros,
the functions and the variables. It puts the old value back afterwards
whatever happens, and gives the definition what was noted. The block above fills one of the three places
in each branch. A `progn` at
top level is taken apart, each part a top-level form of its own, as
`compile-file` treats it (CLHS 3.2.3.1), and each part that defines something is recorded as a definition of its
own, with its own notes, so that `(progn (defun p1 () (g)) (defun p2 ()
(p1)))` records two definitions, and `who-calls` finds `p1` as a caller of
`g`. At first the parts were not recorded at all, so a macro redefined
under them never marked them stale; the review after phase 4 found that
(#184; chapters 101 to 103 tell the rest of that review). It found too that `setf`
expanded a place with `macroexpand-1`, not through the compiler, so a
macro used as a place went unnoted; `setf` now notes it. The notes change
nothing the compiler produces, so the fixpoint, our check that the compiler
compiles itself into exactly the same code generation after generation
(chapter 42), holds without help.

With the notes kept, the world can answer two questions. We used SBCL's
names for them, from its `sb-introspect` module:

```lisp
(who-calls 'next)              ; the definitions that call NEXT
(who-macroexpands 'bump)       ; (#<DEFINITION :FUNCTION NEXT>)
```

The same notes give a warning when a definition names something nobody has
defined (#110). `eval` keeps what each definition named, and when the unit
ends, a line at a terminal, a file given to `load` or an entry in the
listener, it warns of each function or variable that is still undefined:

```
WARNING: undefined function: UNDEFINED-THING-ZZ
WARNING: undefined variable: UNBOUND-ZZ
```

The review after phase 5 (#211) found two of these warnings wrong. A
variable can be made special just where it is used, `(defun f () (declare
(special x)) x)`, which reads whatever dynamic binding of `x` is in force
when `f` runs. The compiler knew `x` was not lexical there, but it noted the
read like any other, and the warning called `x` undefined, where SBCL says
nothing. The compiler now asks `%declared-special-p`, which looks for a
`special` declaration naming the variable in the scope around the read, and
notes the read only when there is none. The second was the name of a setf
function. `(setf (accessor x) 2)` calls the function `(setf accessor)`,
which Quokka keeps in an uninterned symbol named `(SETF ACCESSOR)`
(chapter 66), so the note held that symbol and the warning printed
`#:|(SETF ACCESSOR)|`. The symbol now carries its owner on its property
list, and the warning names the function as it was written, `(SETF
ACCESSOR)`.

## Stale, not recompiled at once

When a macro is defined, every definition that expanded it is marked
*stale*: its code is older than what its form now means. So is every
definition that called the name as a function, which matters when a
function is written before the macro it uses: compiled then, it called a
function that did not exist, and now it should expand a macro.

We considered recompiling stale definitions at once, as soon as the macro
changes, and decided against it. A program changing a set of macros
together would recompile everything after each one, half of it against a
set of macros that was not finished. Genera's answer was a command,
*Compile Changed Definitions*, which a person runs when they are ready, and
Smalltalk's `compileAll` is the same idea. Quokka's is
`recompile-stale-definitions`.

## Recompiling

Recompiling a definition evaluates its kept form again, in the package it
was read in, as a new version that keeps the same text and place:

```lisp
(stale-definitions)              ; (#<DEFINITION :FUNCTION NEXT>)
(recompile-stale-definitions)
(next 1)                         ; 101
```

Stale definitions are recompiled in two rounds. Macros come first, in the
order they were made, and again and again until no macro is stale, since
recompiling one macro marks stale whatever expanded it, another macro
perhaps. Then every other stale definition is recompiled, once: only a
macro's definition makes anything stale, so nothing in the second round
can undo the first. A macro is recompiled at most four times, so that two
macros that use each other do not go round for ever.

The first version had one round, in the order the definitions were first
made, and recompiled no definition twice. The review after phase 4 found
the order wrong (#184):

```lisp
(defmacro k () 1)
(defun x () (list (k) (m)))
(defmacro m () (list 'quote (list :m (k))))
(defmacro k () 2)
(recompile-stale-definitions)   ; recompiled X, then M
(x)                             ; (2 (:M 1)), where it should be (2 (:M 2))
```

`x` was older than `m`, so it was recompiled first, while `m` still
expanded with the old `k`. Recompiling `m` then marked `x` stale again, and
the rule of no definition twice stopped there, leaving `x` stale and
wrong. A recompiled definition is a new version with a new number, so the
order the definitions were made in had also drifted with each recompile.

## What did it cost?

No Rust. A few lines in the compiler, which note references and decide
nothing, and the rest in `definitions.lisp`. A Rust test checks the
cross-reference, the marking and the recompiling, since none of it is
Common Lisp's and SBCL cannot be the oracle.

## What is still missing?

The cross-reference covers functions called by name and macros expanded.
The variables a definition reads without a binding around them are noted
too, but only for the warning about undefined variables: a definition does
not keep them, so nothing answers who reads a variable, and a variable set
or bound is not noted at all. Nor are functions inlined, since the
compiler inlines none. A function passed as a value, `(mapcar 'f ...)`, is
not a call the compiler can see. The system's own definitions, recorded
since chapter 118, keep no references, so `who-calls` knows only what a
person's definitions call. And the index is a walk over every definition,
which is quick for the hundreds a person types; #126 plans a who-calls
index kept up to date as definitions are installed, for when there are
thousands, and it is not built.
