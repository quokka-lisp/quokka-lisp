<p align="center">
  <img src="assets/brand/01_Logos/logo-horizontal-transparent-1440x360.png" alt="Quokka Lisp" width="560">
</p>

# Quokka

> A modern Lisp-machine-style environment: a small Rust VM running a Common
> Lisp subset, browser-first via WASM, with a live, presentation-based UI.

Quokka is one live Lisp world, with the VM, the language, the editor, the UI
and the tools in a single image, small enough for one person to understand
completely. It takes its soul
from the Lisp machines, its malleability from Smalltalk and its discipline of
smallness from [Oberon](https://people.inf.ethz.ch/wirth/ProjectOberon/index.html),
whose revised edition is free, covers the operating system, the compiler, the
editor and the Verilog for the CPU it runs on, and is the standing proof that
a whole system can be small enough to read.

## Why it might interest you

### You can change a program while it runs

When a program fails in Quokka, the computation it was in the middle of is
kept. The world stops, shows you the stack, and waits while you redefine the
function that failed; then it runs the failed call again with the new
definition, and the program carries on from there:

```
quokka> (defun broken (x) (error "broken ~a" x))
BROKEN
quokka> (defun caller (y) (list :got (broken (* y 2))))
CALLER
quokka> (caller 5)

debugger invoked on a SIMPLE-ERROR: broken 10

Type HELP for debugger help.

restarts (invokable by number or by name):
  0: [ABORT] Return to the top level.

0: (BROKEN 10)
0] backtrace
0: (BROKEN 10)
1: (CALLER 5)
0] (defun broken (x) (+ x 1))
BROKEN
0] restart-frame
(:GOT 11)
```

This is how the Lisp machines worked, and how Smalltalk still does. It needs
more than a debugger. Every call frame keeps its arguments so that it can be
run again, every definition keeps its source text and its earlier versions,
and the system knows which functions call which and which macros they use,
so that the code a changed macro expanded into can be found and recompiled. A
world is saved to a file whole, a computation stopped half way included, and
loading the file resumes it where it stopped.

### The screen is made of objects

Quokka runs in a browser tab, compiled to WebAssembly, and everything on its
screen is drawn by Lisp. A value the listener prints is a **presentation**: it
knows which object it stands for, so you can right-click it to inspect the
object, or drag it into the form you are writing. Your own programs draw the
same way. This is part of the Tower of Hanoi tutorial, which shows the puzzle
in a window with Back and Forward buttons, and which the test suite types
into the listener form by form to check that it runs as written:

```lisp
(defmethod display-viewer ((v hanoi-viewer) stream)
  (let ((pegs (aref (all-positions v) (current-step v)))
        (n (disks v)))
    (with-drawing (stream :width 300 :height 180 :scale :fit)
      (draw-rectangle* 10 160 290 166 :ink +structure+)
      (dotimes (peg 3)
        (let ((x (peg-x peg)))
          (draw-rectangle* (- x 2) 50 (+ x 2) 160 :ink +structure+)
          (loop for disk in (reverse (aref pegs peg))
                for level from 0
                do (draw-disk stream disk n x level)))))))

(define-command (step-forward :applies-to hanoi-viewer
                                     :label "Forward" :keys (:arrow-right) :bar t
                                     :when (< (current-step v) (last-step v)))
    (v)
  (incf (current-step v)))
```

Reload the tab and the world comes back as you left it, from a snapshot of
its heap and journals of what changed since, kept in the browser's private
file system.

### All of it is small enough to read

The part written in Rust is only the machine: tagged words, the heap and its
garbage collector, saving and loading images, a bytecode interpreter, and the
glue to a terminal or a browser. Everything above that line is Lisp, in this
repository: the compiler, the reader and printer, CLOS, conditions and
restarts, the debugger, threads and channels, the display, the listener and
the inspector. The compiler compiles itself, and a standing test checks that
it produces exactly the same code generation after generation. If you want to
know how any part of the system works, you can read it, in the language you
are using, and change it in the running world.

### It is Common Lisp, checked against SBCL

Quokka implements a subset of Common Lisp, and does not invent a dialect of
its own. Where it implements a feature it has to behave as SBCL does: every
test file in `tests/lisp/` is run on both, and their output must agree byte
for byte. Against ansi-test, the standard's own conformance suite, 16,772 of
18,481 tests pass in the eighteen groups we run, and a test that passes once
is never allowed to stop passing. The standard is the reference, and the
section [below](#what-quokka-is-measured-against) lists where to read it.

### It comes with a book on how it was built

[*The Road to Quokka*](book/README.md) is written alongside the system, in
the spirit of Tanenbaum's operating systems books. It explains each part as
it is built, and why it was built that way, including the decisions that
were wrong the first time, and assumes no prior knowledge of language
implementation: it explains what a garbage collector is, what `car` and `cdr`
are, and why a program would want to compile itself. A hundred and forty-two
chapters are written so far; start with
[What has to be built](book/src/what-has-to-be-built.md), which is the map.

```
mdbook serve book --open     # needs `cargo install mdbook`; optional
```

## Where it stands

Seven of the nine phases on the roadmap are finished, the last on 3 Dec
2026, when the Rolodex tutorial first ran as written. Phase 7, the
environment you would do daily work in, has met its gate, the Tower of
Hanoi and the Rolodex followed to the end, and a system can be kept as files
in a folder, such as a Git checkout: a definition has an editor of
its own, which installs it on Cmd-Enter, a browser lists every package's
definitions, a package opens as one text whose install changes only
what was changed in it, the screen has desktops, one per task, and F1
lists every command and every key. Then comes phase 8, images, sound and a frame
clock for games. There is no pretty printer and no
pathnames yet, and Quokka is not yet as fast as we want it.

[`CHANGELOG.md`](CHANGELOG.md) lists what exists, what does not, and how each
phase went. The design and the roadmap are in
[`docs/design.md`](docs/design.md).

## Trying it

Requires a rustup-managed stable toolchain; `rust-toolchain.toml` pins it and
installs the `wasm32-unknown-unknown` and `wasm32-wasip1` targets.

```
./scripts/check.sh                                # everything CI runs, and GC torture and wasmtime
cargo run --release -p quokka -- build world.qi   # make a world
cargo run --release -p quokka -- world.qi         # work in it; :save FILE keeps it
scripts/environment.sh                            # the environment in a browser, on port 8080
```

`wasmtime`, `wasm-pack`, `node` and `sbcl` are optional, and `check.sh` skips
those legs and says which. The environment needs `wasm-pack` and Python's
`http.server`.

**[`docs/manual.md`](docs/manual.md) is the developer manual**: running a
world in a terminal and in the browser, making a world with the cold build
and rebuilding it warm, the bootstrap round, every kind of test, and how to
add a test, a library file, a primitive or a chapter.
[`CLAUDE.md`](CLAUDE.md) has the rules that must not be broken.


## Layout

```
crates/quokka-vm         the machine: tagged words, heap, GC, bytecode VM, images — no host dependencies
crates/quokka-bootstrap  the cold build: the Rust reader and the interpreter that make the first world
crates/quokka            the `quokka` program: runs a world, builds and rebuilds one
crates/quokka-wasm       the browser host (loads a world, runs it in slices); www/ holds the
                         environment page, its renderer, and the dev console
lisp/prelude.lisp        the core library, interpreted by the cold build
lisp/compiler/           the compiler, in Common Lisp (tier 0 only)
lisp/library/            everything else, in Lisp: packages, reader, printer, eval, the rebuild,
                         CLOS, conditions, the debugger, threads, the display, the listener,
                         presentations and commands, stores and journals
tests/lisp/              differential tests — the same file run interpreted, compiled, and in SBCL
tests/ansi/              the runner and baseline that measure Quokka against ansi-test
tests/steps/             the step benchmark's forms and baseline
book/                    The Road to Quokka
docs/design.md           the design, and the roadmap
docs/manual.md           the developer manual: building, running, testing
CHANGELOG.md             what exists, what does not yet, and how each phase went
docs/tutorials/          three programs a user should be able to type; each is a phase's gate,
                         and the first two are followed from their text by a test
docs/*.md                one design document for each step that needed one: bytecode, CLOS,
                         conditions, definitions, frames, debugger, processes, display
assets/                  mascot, icons, palette
```

## How the work is tracked

Every development step and open decision is a
[GitHub issue](https://github.com/quokka-lisp/quokka-lisp/issues) before it is
code, with the reasoning in the comments.
[#9](https://github.com/quokka-lisp/quokka-lisp/issues/9) tracked phase 0,
[#18](https://github.com/quokka-lisp/quokka-lisp/issues/18) tracked tier 0, and
[#23](https://github.com/quokka-lisp/quokka-lisp/issues/23) tracked phase 1,
[#39](https://github.com/quokka-lisp/quokka-lisp/issues/39) phase 2,
[#123](https://github.com/quokka-lisp/quokka-lisp/issues/123) phase 3,
[#134](https://github.com/quokka-lisp/quokka-lisp/issues/134) phase 4 and
[#199](https://github.com/quokka-lisp/quokka-lisp/issues/199) phase 5, all
closed; [#144](https://github.com/quokka-lisp/quokka-lisp/issues/144) is the
review after phase 4, with a table of its decisions; a
`decision` issue closes when the reasoning is recorded in the design and the
book, not when the code lands.

## What Quokka is measured against

Quokka is a Common Lisp subset, and rule 6 says that where it implements a CL
feature the behaviour must match. That means the standard is not background
reading: it is the specification the differential tests check against, and
when SBCL and Quokka disagree the first question is always what the standard
actually says.

- **[common-lisp.net/documentation](https://common-lisp.net/documentation)** —
  the hub: books, the standard, the libraries, and which rendering of the
  standard to read. Start here if you want one link.
- **[The Common Lisp Metaspec](https://metaspec.dev/)** — the draft standard
  (X3J13/94-101R) rendered from its original TeX sources, with errata,
  addenda and the X3J13 cleanup issues. It is also published **as
  s-expressions**, in a `(node-type plist children*)` format
  ([source](https://codeberg.org/dlowe/metaspectre)), which makes the
  specification something a Lisp program can read, not only a person.
  Alternatives: [Community Spec](https://cl-community-spec.github.io/pages/index.html)
  and [Novaspec](https://novaspec.org/).
- **[The Common Lisp Documentation Project](https://lisp-docs.github.io/)** —
  open-source and **MIT-licensed**: the standard with community-written
  explanations and examples, plus a tutorial and how-to guides.
  - [Technical reference](https://lisp-docs.github.io/cl-language-reference/) ·
    [Tutorial](https://lisp-docs.github.io/docs/tutorial) ·
    [How-to guides](https://lisp-docs.github.io/docs/howto)
- **[The Common Lisp Cookbook](https://lispcookbook.github.io/cl-cookbook/)** —
  task-shaped rather than specification-shaped, with worked code. The one
  reference here written from the user's chair, and so the one that answers
  *what does idiomatic Common Lisp look like*, which is the question that
  decides what the prelude should support. BSD-style licence.
- **[The Common Lisp HyperSpec](http://www.lispworks.com/documentation/HyperSpec/Front/index.htm)**
  — the hyperlinked edition most books and tools point to, and what *CLHS* in
  this repository means. **Not free**: LispWorks permits only complete,
  unmodified, non-commercial copies and no derivative works, so it can be
  linked and cited here but not quoted into the book or the tests.
- **ANSI INCITS 226-1994** is the published standard, and is neither free nor
  online. The final draft is, which is what every rendering above is made
  from.

## Licence

MIT. See [`LICENSE`](LICENSE). The brand assets in `assets/` are covered by the
same licence.

`lisp/library/loop.lisp` is a port of MIT LOOP, taken from SBCL. Portions of
LOOP are Copyright (c) 1986 by the Massachusetts Institute of Technology, and
portions are Copyright (c) 1989, 1990, 1991, 1992 by Symbolics, Inc. Copying
and distribution of that file is by permission of M.I.T. and of Symbolics,
under the notices at its head, which allow use, copying, modification and
distribution without fee; SBCL's changes to it are in the public domain.
