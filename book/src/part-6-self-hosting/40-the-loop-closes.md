# The loop closes

> **Where this fits.** Chapter 38 put the reader in Lisp, and chapter 39 the
> printer. Both worked, but the system did not use them for its own work: the
> REPL and the tests still read with the Rust reader, and that had just cost
> chapter 39 sixty-six disagreeing tests. This chapter adds the missing
> letter of R-E-P-L, `eval`, and `load` with it, and moves the whole loop into
> Lisp. From here, a built image reads, evaluates and prints entirely in its
> own Lisp. What it unlocks is step E, the image rebuilding itself from
> source, and through that the fixpoint.

*Status: done, issue #47. The cold build reads the library files with the
Rust reader, since nothing else can run before the library is loaded; from
step E (chapter 41) the warm rebuild reads them with the Lisp reader.
Chapters 53 and 91 settled two of the things this chapter left out, and its
last section says which.*

## eval is compile, then call

A Lisp `eval` can work in two ways. An **interpreting** `eval` walks the form,
as Quokka's Rust interpreter does. A **compiling** `eval` compiles the form and
runs the result. SBCL does the second by default (its `*evaluator-mode*` is
`:compile`), and #25 decided long ago that a built Quokka world never
interprets, so the decision was already made. This is `eval` as this step
wrote it:

<!-- historical -->
```lisp
(defun eval (form)
  (funcall (compile-form form)))
```

Today's `eval`, in `lisp/library/eval.lisp`, still ends in that call, but
it no longer starts there. It first expands the form and evaluates the parts
of a top-level `progn` or `eval-when` one by one, as the standard says a
top-level form is processed; around a defining form it records the
definition and what it refers to (chapters 84 and 85), and it refuses a
person's definition of a system name (chapter 54). The core is unchanged:
whatever is not split up is compiled and the result called.

One line of Lisp, and it did not work the first time. `compile-form` returns a
raw compiled `Function`: code, constants, nothing else. The VM only knew how to
call a **closure**, a function paired with the variables it captured (chapter
10), so `funcall` refused it. The fix was six lines in `vm.rs`, where a
`Function` on its own is called as a closure that captured nothing. That also
makes `compile-form`'s result a real function, which is what CL's `compile`
returns.

`eval` sees the **dynamic** environment, meaning special variables, but not the
**lexical** one:

```lisp
(let ((*dynamic* 'inner)) (eval '*dynamic*))   ; INNER
(let ((lexical 1)) (eval 'lexical))           ; error: LEXICAL is unbound
```

That is the standard's rule, and the reason is visible in the code. The form is
compiled on its own, in an empty scope, so the compiler has no way to know that
`lexical` was a local somewhere else. A special variable is found through its
symbol (chapter 35), in the running process's own cell for it or else in the
symbol's global value (chapter 105), and the compiled code finds it there.

### Compiling inside a compilation

When this step began, `compile-form` kept its work in progress in five global
variables: `%code`, `%constants`, `%constant-count`, `%open` and
`%local-macros`. It started each compilation by resetting them, which made it
not **re-entrant**, meaning not safe to call again before the previous call
had finished. The set has changed since. #111 (chapter 28) moved `%open` and
`%local-macros` into the environment, which is an argument and needs no
saving, and gave the constants a table, `%constant-table`. So the work in
progress is four globals, `%code`, `%constants`, `%constant-count` and
`%constant-table`, and with `%pending-name`, `%toplevel-form` and
`%references` the compiler keeps seven, which every thread binds at its base
(`%thread-run`, chapter 91).

Nothing seemed to call it that way, until you notice when macros run. A macro's
expander runs *during* the compilation of the form that uses it, so an expander
that calls `eval` starts a second compilation while the first is half done. We
asked whether this limit would cause trouble later, so it was tested:

```lisp
(defmacro at-expansion () (list 'quote (eval '(list 1 (+ 1 1)))))
(list (at-expansion) :between (at-expansion))
```

SBCL answers `((1 2) :BETWEEN (1 2))`. Quokka answered `(1 2)`, with no error.
The inner compilation reset the globals, and the outer one finished with the
inner one's code. That is the worst kind of failure, a wrong answer that looks
like a right one.

The compiler already knew the cure. A `lambda` inside a form is compiled on its
own, and `%assemble-lambda` saves the outer accumulators first and restores
them afterwards. `compile-form` now does the same, inside an `unwind-protect`,
so that a nested compilation that fails halfway, such as `(eval '(if))` caught
by `ignore-errors`, still gives the outer one its work back. It cost ten lines
of Lisp and no Rust, and the tests now cover three levels of nesting and a
nested failure.

Re-entrant is not the same as safe for concurrency, though. Once phase 3 had
processes, the scheduler could switch from one compilation to another in the
middle of both, and saving and restoring around a call does not help with that,
because the two compilations are interleaved rather than nested. We recorded
that case in #34, the issue collecting what the code must not rule out before
phase 3. The options there were a lock that lets one process compile at a
time, or compiler state passed explicitly instead of kept in globals. Special
variables would have been the idiomatic third option, but they were out,
because the Rust interpreter that runs the compiler during the bootstrap has
no dynamic binding. Phase 3 found a fourth way (chapter 91): the compiler
keeps its globals, and every thread binds them as special variables at its
base, in Lisp, where the interpreter never runs. A `setq` of `%code` in one
thread then writes that thread's binding, and the compiler did not change.

## load

`load` reads a file form by form and `eval`s each one. A file name went to the
host as a `%read-source` request (chapter 31), and a stream is read directly,
which is how the tests load without a file system. Since chapter 128 the name
is looked for first among the files a world keeps itself, the image host, so
that a program can load a file it wrote, and only then asked of the host;
`%load-text` makes that choice.

The interesting part is two variables it rebinds, `*package*` and
`*readtable*`. Here is `load` as it is, with the two variables later steps
added, which name the file being loaded, and a warning chapter 85 added at
the end:

```lisp
(defun load (source)
  (let ((stream (if (stringp source)
                    (make-string-input-stream (%load-text source))
                    source))
        (*load-pathname* (if (stringp source) source nil))
        (*load-truename* (if (stringp source) source nil))
        (*package* *package*)
        (*readtable* *readtable*))
    (%load-forms stream)
    ;; A file is a unit: what it named and never defined is said now.
    (%warn-undefined)
    t))
```

A file usually begins with `(in-package :something)`. Because `load` binds
`*package*`, that change lasts until the end of the file and no further, and
the caller's package is unchanged when `load` returns.

That `let` contained the step's one real bug. The first test of `load` found
the package change *leaking*: after loading a file containing `in-package`, the
caller was in the wrong package. The cause was the order of the library's
files. `*package*` is given its value in `packages.lisp`, the last file,
because there are no packages before that, so when `eval.lisp` was compiled,
`*package*` was not yet a special variable. A `let` of an ordinary variable
compiles to an ordinary local, so `load` made a local copy that nothing read,
while `in-package` changed the real one.

This is a classic trap. A variable must be **proclaimed special** before any
code that binds it is compiled, because the compiler decides at compile time
whether a binding is lexical or dynamic. It is why Common Lisp programs put
their `defvar`s first. The fix is one line at the top of `reader.lisp`, the
first file to use `*package*`:

```lisp
(defvar *package*)
```

A `defvar` with no value proclaims the variable special and gives it nothing.
`packages.lisp` gives it its value later.

## The loop, in Lisp

A **REPL** is four steps in a loop: read, evaluate, print, and go round again.
Until now the loop was Rust (`vm::compile_and_run_forms`), reading with the
Rust reader, calling the image's compiler, running the result and printing with
the Rust printer. It could live in Lisp, with each host only calling it, or
stay in Rust, with each step a call into Lisp.

We chose Lisp. The loop is `%host-step`, in `eval.lisp`, and this was its
first version, the code of this step:

<!-- historical -->
```lisp
(defun %host-step (ignored)
  (handler-case
      (let ((form (read %host-input nil %end-of-input)))
        (if (eq form %end-of-input)
            (list :eof)
            (list :value (prin1-to-string (eval form)))))
    (error (condition) (list :error (%condition-text condition)))))
```

A host hands it some text once, then calls it until it says `:eof`. Each call
reads one form, `eval`s it, and prints the value, or catches the error so the
next form still runs, as a REPL must.

The loop in `eval.lisp` today no longer catches the error. Catching it
meant that an error at the top level was handled before it could reach the
debugger, so chapter 82 turned the design round: `%host-step-reading` reads
and evaluates the form inside a `restart-case` that offers an `abort`
restart, an unhandled error goes to the debugger like any other, and the
debugger invokes that `abort`, which tells the host what went wrong. Chapter
88 then let a form read the console in the middle of a step. What stayed is
the contract with the host: each call reads one form and answers with
`:eof`, the form's values, or an error. The Rust side, `vm::eval_source`, is only
a loop that calls this and relays what comes back. The REPL with an image uses
it, and so does the compiled leg of the differential tests.

That loop printed one value. `prin1-to-string` of a call sees only the first
of its values, so `(floor 7 2)`, whose values are 3 and 1, printed `3`, and
`(values)`, which has none, printed `NIL`. A person at the terminal saw less
than SBCL's REPL shows, and less than the browser's listener (chapter 98)
would show later, and the review after phase 5 found it (#258). The loop now
keeps every value and answers with a list of their texts, `(:values "3"
"1")`, or `(:values)` for none:

```lisp
(progn
  (setq - form)
  (let ((values (multiple-value-list
                 (%eval-read-form form %host-input start nil))))
    (%note-repl-values form values)
    (cons :values (mapcar #'prin1-to-string values))))
```

The terminal prints them a line each and `; No values` for none, as SBCL
does. The differential tests still compare one value, the **primary value**:
the first, or `NIL` when there are none, which is what the oracle's `(eval
form)` hands SBCL's side. `%note-repl-values` is the listener's, and chapter
98 shows it.

Keeping the values broke the fixpoint the first time the check ran. The
fixpoint is our test that a world rebuilt from a rebuilt world is the same
world, word for word (chapter 42). A rebuild is itself a form the host loop
evaluates, so the world it leaves holds that form in `+` and its report in
`*`; the next rebuild moved them to `++` and `**` and added its own, and
the grandchild was a dozen words larger than its parent. The rebuild now
sets the REPL's variables to nil as it finishes, as it empties the caches
chapter 118 describes, and a rebuilt world starts its history afresh.

What this buys is that everything a person might want to change is now
changeable from inside the running image: how a form is read, how it is
evaluated, how it is printed, and what happens on an error. That is rule 1, and
for a Lisp-machine-style system it is the point, because a debugger, when it
comes, will be a change to this loop, made in Lisp.

## The gap closes

The second decision was which hosts switch now: all that run an image, or only
`eval` and `load`. We chose all of them, and the result is the measurement
chapter 39 was waiting for.

The compiled leg of the differential tests now reads every test file with the
Lisp reader, in `CL-USER`, and prints every result with the Lisp printer. A
test's `a` is now `CL-USER::A`, a symbol of its own, and no longer the `QUOKKA`
symbol the prelude happened to use. The sixty-six forms that printed `QUOKKA::A`
print `A`. **All twenty-two differential files agree with SBCL**, and the gap
chapter 36 opened, where the Rust reader ignored `*package*`, is closed for
everything a built image reads.

The interpreted leg still reads with the Rust reader and prints with the Rust
printer, against the same baselines. Both printers now answer to SBCL for every
test.

The new differential file, `eval.lisp`, tests `in-package` the way a real file
uses it. At top level, it changes how the *next form* is read:

```lisp
(package-name (in-package :eval-test))
(package-name (symbol-package 'fresh-here))   ; "EVAL-TEST"
```

That could not be tested before. With the Rust reader, `fresh-here` was read
before anything could tell it which package to be in.

## What it cost

The step took 75 lines of Rust. Six of them make a compiled function callable, about
fifty-five are `vm::eval_source` and its `Outcome` type, which is the one loop
every host shares, and the rest switches the REPL over. That is more than the
issue estimated, because the shared loop went in the VM crate rather than being
copied into each host. It left 1,365 lines of what was then a 15,000-line
budget for the Rust, a budget we later dropped (chapter 4).

**Lisp:** `eval.lisp`, about 80 lines. **The image:** 348 KB.

## What was not here

When this chapter was written, it listed four things it left out. Two of them
have been built since, and half of a third, and each item says where;
`load`'s keywords, pathnames and `compile-file` are not built.

- The library read in Lisp. The cold build reads `lisp/library/` with the Rust
  reader, which is why `packages.lisp` must stay last. The warm rebuild, step
  E (chapter 41), reads it with the Lisp reader.
- Two processes compiling at once. Compiling was re-entrant, but its state
  was global, and phase 3 was to decide how to share it (#34). Chapter 91 did,
  by binding the compiler's globals at the base of every thread, as the
  section on compiling inside a compilation says.
- `load`'s keyword arguments, `:verbose`, `:print` and `:if-does-not-exist`,
  and pathnames, so a file is just a name the host understands. Neither is
  built: `load` takes one argument, and `(load stream :verbose nil)` is a call
  with too many.
- `compile` and `compile-file` as CL names them. `compile-form` is the
  machinery under both. `compile` came in chapter 53, as a thin layer over
  `compile-form`. `compile-file` is not built, because nothing writes compiled
  code to a file.

The twenty-two differential files have grown with the library, to 76 in
`tests/lisp/` on 4 Dec 2026, and `a_rebuilt_world_passes_every_differential_file`
holds every one of them to SBCL's answers in a rebuilt world as well as a
built one.

---

**References.** CLHS `eval` and `load` (the "Evaluation and Compilation"
dictionary, chapter 3), and 3.2.2 on what compiling a form means. SBCL's
manual on `*evaluator-mode*`. Abelson and Sussman, *Structure and
Interpretation of Computer Programs*, chapter 4, for `eval` as the heart of a
Lisp, here replaced by a compiler.
