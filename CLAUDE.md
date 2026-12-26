# Quokka — notes for Claude Code

Quokka is a modern Lisp-machine-style environment: a small Rust VM running a Common Lisp subset, browser-first via WASM, with a live, presentation-based UI. The full design is in `docs/design.md` — read it before making structural changes.

## Where we are

Phases 0 to 7 are complete; each gate is a standing test. Phase 7, the
environment, met its gate on 26 Dec 2026: the Tower of Hanoi and the Rolodex
tutorials are followed in full, from their own text
(`scripts/smoke-wasm.mjs`, `scripts/tutorials.mjs`). **Phase 8 · Frames,
keys, images and sound is next** (#346, planned and not begun). Its gate:
*Quokka Hop (`docs/tutorials/quokka-hop.md`) at 60 frames a second*; the
tutorial's header says what of it is built. The two phases changed places on
4 Dec 2026 (#323), so text from before then has their numbers the other way
round.

**Work is paused** (Carsten, 26 Dec 2026). Do not start phase 8 until told
that work resumes; then begin at step A of #346.

| Phase | Gate | Tracking |
| --- | --- | --- |
| 0 · Spike | `(fact 20)` runs; the GC survives a stress test | #9 |
| 1 · Bytecode and image | an image saves, reloads and resumes where it left off | #23 |
| 2 · Self-hosting | the compiled compiler reproduces itself; tier 1 measured against ansi-test | #39 |
| 3 · Conditions and processes | a function fixed from inside its error and its frame retried | #123 |
| 4 · Renderer and live text | edit and evaluate a form in the browser | #134 |
| 5 · Presentations and commands | the Tower of Hanoi tutorial runs as written; a reload keeps the listener | #199 |
| 6 · Tables, fields and stores | the Rolodex tutorial runs as written and survives a reload | #297 |
| 7 · The environment | the Tower of Hanoi and the Rolodex tutorials run as written, in full | #333 |
| 8 · Frames, keys, images and sound | Quokka Hop at 60 frames a second | #346 |

**The review after phase 5 is #211** (2 Dec 2026; 85 issues, #212 to #296).
Its thirteen decisions were taken the same day and are recorded on their
issues and in the design documents. Phase 6 built #269 (layout slots),
#257 (files on the image host), #219 and #220 (every listener form
journalled with the host's answers and replayed), #253 (a person's
definition of a system name refused), #242 (events as objects) and #241
(the keyboard alone), and after the gate #223 (a replayed form's step
allowance), #249 (Stop only asks; only the main process runs while
winding down), #265 (a background debugger says one line before it waits),
#250 (the heap's reserve comes back as soon as it fits) and #247 with #244
(a dead symbol's cell index freed; indices verified on load). This one is
**decided and standing**, so read the issue before writing a chapter:

- #296 every book chapter is true of the system as it is, with its history
  told inside it.

Two numbers that are asserted in tests and change with the library: a warm
rebuild reports `(:FORMS 3989 :REPLACED 2823)` (`differential.rs`), and the
image format is 14.

**Where the history is.** This file holds what is standing. How each step
went, what it found and what it cost is in `CHANGELOG.md`, in the book, in
the issues, and, as it was written step by step in this file until 2 Dec
2026, in `docs/history.md` (#272). A statement there was true when written
and may not be now.

**The design documents:** `docs/design.md` (read it before a structural
change), `docs/bytecode.md`, `docs/clos.md`, `docs/conditions.md`,
`docs/definitions.md`, `docs/frames.md`, `docs/debugger.md`,
`docs/processes.md`, `docs/display.md`, and `docs/manual.md` for people.

**Carsten, 25 Nov 2026: work through every outstanding step without asking;
do it the right way now; when in doubt, as SBCL does.**

## Invariants

Each of these was learned by breaking it. They are worded as they hold now;
`docs/history.md` and the issue named say how each was found.

### The three tiers

- **Tier 0 is the prelude and the compiler** (`lisp/prelude.lisp`,
  `lisp/compiler/compile.lisp`), which the interpreter runs during the cold
  build (rule 5). **Tier 1 and 2 are the library, `lisp/library/`, compiled
  only**: listed in `boot::LIBRARY`, loaded by `build_image` after pass 2,
  never seen by the interpreter.
- **A person's defining form that names a `COMMON-LISP` symbol, or one
  external in a `QUOKKA-` package, is refused** with a `package-error` and a
  `continue` restart (`%check-system-name` in `eval`, #253). Only a form
  `eval` is given is checked, and only while `%recording-definitions`: the
  cold build compiles without `eval` and the rebuild binds it to nil.
- **`%library-files` in `rebuild.lisp` must match `boot::LIBRARY`** (a test
  checks).
- **Rust only where it must be.** The default for every feature is Lisp. A
  step that needs Rust says what and why that part cannot be Lisp.
- **Lisp sources are embedded with `include_str!`**: after editing a `.lisp`
  file, rebuild the `quokka` binary before `quokka build`, or the world is
  made from the old text.
- **Every `%` name shares package `QUOKKA` with the compiler: before adding a
  `%` helper, search `lisp/` for it.** Five accidents (`%position`,
  `%stream-column`, `%common-lisp-package`, `%complete`, `%proper-list-p`).
  `scripts/check-lisp-names.sh` (in `check.sh` and CI) fails for a name
  defined in two files unless `scripts/lisp-names-allowed.txt` lists it with
  its reason, and for a listed name no longer defined twice (#255). It does
  not see two definitions in one file, a definition later on a line, or one
  a macro writes (`define-command`, a structure's accessors).
- **A library file cannot use a `setf` place or a macro that a later file
  defines**: call the setter, or the function under the macro (`do-symbols`
  is in `packages.lisp`, the last file; call `%accessible-symbols`).
- **A special variable must be proclaimed before anything binds it.** In a
  file, a `defvar` goes above the first function that binds the variable
  (`reader.lisp` opens with `(defvar *package*)`; `%host-answers`
  is in `definitions.lisp` because that loads first).
- **The cold build's Rust reader knows no float literal and no `#x`**: in the
  library write `(%parse-double "1.5")` and decimal integers.
- **`generic-functions.lisp` runs while the library loads, before
  `eval.lisp`**: no `fdefinition` (use `%defined-function`), no
  `special-operator-p`, no `lambda-list-keywords`.
- Quokka's own packages: `QUOKKA` (internal), `QUOKKA-MOP` (made before
  `QUOKKA`, which uses it), `QUOKKA-DEBUG`, `QUOKKA-THREAD`, `QUOKKA-GRAY`,
  `QUOKKA-UI`, `QUOKKA-ENV`, `QUOKKA-STORES`. **A new system package joins
  the list in the warm rebuild's `%current-definitions`**, or `%check-replaced`
  does not cover it.

### The fixpoint and the warm rebuild

`the_compiler_reproduces_itself`, `a_rebuilt_world_is_the_same_world` and
`the_fixpoint_notices_a_change` (`differential.rs`) hold C1, C2 and C3 equal.
**A change that makes them fail changed how the compiler compiles itself:
find out why** (dumps in `target/fixpoint/`).

- **The compiler expands macros itself and never calls `macroexpand-1`**, so
  the library can redefine it.
- **Backquote must expand exactly as `reader.rs::quasiquote` does**;
  `the_lisp_reader_reads_the_system_as_the_rust_reader_does` keeps it true.
- **Never give the library's `setf` its own path for a place the prelude
  knows**: such a place goes to the prelude's `%setf-known-place`.
- **Never define a library compiler macro for a function the compiler
  calls.** `%compiler-macros` and `%global-symbol-macros` are empty whenever
  the compiler compiles itself.
- **`structures.lisp` must not use `defstruct`**; a layout is a hand-written
  simple vector.
- **Never redefine the primitives `%condition-type` and
  `%condition-message`**: the compiler reads conditions through the
  prelude's `%condition-type-of` and `%condition-message-of`. A compiled
  `handler-case` clause is `(if (%fboundp 'class-of) (typep c 'type)
  <lattice test>)`, inline.
  The prelude's `handler-case` keeps its `HANDLER` records, and `signal`
  walks them and the `handler-bind` clusters in their true dynamic order
  (`%handler-marks`).
- **Nothing the rebuild runs may depend on addresses or on a counter that
  differs between two rebuilds.** So: `%dispatch-epoch` and
  `%readtable-changes` are fresh conses, never counters; `%rebuild-world`
  binds `*gensym-counter*` to 0; a specializer keeps its own direct methods
  (no `eq` table keyed by specializer); the rebuild empties `%constructors`,
  `%method-initargs-cache` and `%plain-class-cache` at its end, and sets the
  REPL's variables (`*`, `+`, `/` and kin) to nil, since the host loop keeps
  the rebuild's own form and report in them (#258).
- **What a rebuild defines again is replaced in place, never added to**:
  debugger commands (`%define-debugger-command`), commands (`%commands`),
  structure layouts, and the CLOS bootstrap, which **runs in idempotent
  stages and must stay safe to run twice**.
- **`clos.lisp` must not define the public names that
  `generic-functions.lisp` makes generic** (`make-instance`,
  `shared-initialize`, `class-name` and the rest): only `%` workers, or a
  rebuild replaces the generic functions.
- **A list of methods kept for a check must be found with `find-method`
  right after the `defmethod`s, never copied from the generic function.**
- **A rebuild's step budget is 400 times a form's.** A `BudgetExhausted`
  rebuild that finishes in normal time with more budget is not a loop.
- A new library form changes the rebuild's report; update the assertion.

### The compiler

- **The lexical environment is one list**, `env`, innermost entry first,
  each `(kind . contents)`. **Every entry must be a cons.** A new kind that
  the machine builds a scope for must be added to `%run-time-scope-p`, or
  every depth past it is off by one. The library reads an environment only
  through `%environment-macro`, `%environment-symbol-macro` and
  `%environment-function-p`.
- **An expander is a function of the form and the environment**, as in CL.
- **A call of `error` or `invoke-debugger` is never a tail call**
  (`%never-returns-p`), so the signalling frame survives.
- `compile-form` is re-entrant; **`%thread-run` binds the compiler's globals
  at every thread's base**, which is what makes it safe in two threads.
- A function is assembled under its name (`%pending-name`); a method by
  `(declare (%named name))`. `%assemble` verifies the function it makes.
- The compiler notes references into `%references` and decides nothing by
  them.

### The machine

- **Errors.** `EvalError::Fault` is the machine's own and never catchable.
  `BadSyntax` is the program's syntax and `BadCall` a bad call, both
  catchable `program-error`s. A full heap is a `storage-condition`, not an
  `error`. With the library loaded, a machine error is a call of
  `%signal-machine-error` at the point of the error; **a machine
  `type-error`'s datum comes from `%primitive-argument-types`**
  (`conditions.lisp`): add a primitive there when a test wants its datum.
- **Strings**: only `string_length` and `string_char` in `heap.rs` know the
  layouts (one scalar a word; packed one byte; packed two bytes,
  `PACKED_WIDE`). Never `raw_slot` on a string.
- **Symbols.** Anything that puts a symbol on the obarray goes through
  `intern_in`, or the index will not know it. A symbol the machine needs by
  name on a hot path comes from the symbol cache (`Mutation::cached_symbol`).
  `intern` in Lisp makes a symbol under `%intern-lock`.
- **Special variables**: read and write one only through
  `binding::value`/`set`/`bind`/`unbind`, never `symbol::VALUE`, which is the
  global value. A cell holds `NO_CELL`, not `UNBOUND`, when the process has
  not bound the symbol; a binding record's `SAVED` may be `NO_CELL`.
  **The collector closes up the cell indices** (#247): after a collection
  the live ones are 0 to n-1 in their old order and each symbol's `CELL` is
  rewritten, so nothing may keep an index without keeping its symbol. A binding makes room (`binding::make_room`) before it pushes its
  record.
- **`Storage::note_store` is the store barrier**: a new way to store a
  reference into an existing object must call it (#86: a generational
  collector is built when one pause is measured over 16 ms).
- **Anything new that writes `Register::Operands` goes through
  `set_register`**, or the machine pushes onto the old stack; the stack is
  read through `Mutation::stack_get`/`stack_set`.
- **Never keep a `Fetch`, or any heap index, across mutations.**
- **`Heap::verify` and `image::load` check everything the rest of the code
  trusts.** A new kind of record, a new slot a walk trusts, or a new scalar
  is checked there. A binding record's symbol (#245), the main process's
  function and request (#246), and the cell counter and each symbol's
  `CELL` (#244) were each trusted unchecked until a review patched them.
- **Frames**: every call frame keeps its call; read one through
  `frame_bounds`. A throw's unwind target is its tag in a cons, a handler's a
  two-slot vector, a frame's a three-slot vector, so a record matches only
  its own kind of unwind.
- `funcall` and `apply` hand one call on at most 64 times.
- **Hashing**: Rust hashes, Lisp compares. `hash::content` is bounded, and an
  object with identity only hashes by its type, never by its address; an
  `eq` table of such keys is marked stale by the collector and rehashed.
- An unwind that passes a record clears the frame pointer when its frame is
  dropped, so fp never lies above sp between steps.
- **The machine has no clock, for good**: `%current-time` and `%TIMER` are
  host requests. **Lisp is never told** when a collection happens or how
  much budget is left (rule 4), nor how much of a process's step allowance
  is left (`process::ALLOWANCE`, #223): it sets one and asks only whether
  it was spent.
- **A new kind of object** needs a kind in the type algebra (`%kinds`,
  `%object-kind`, `%parse-atom`) and, if it can be an array, in `array.rs`.
- **An image moves to a new format through its source**, never by a reader
  for the old one (#145).

### Processes and the host

- **Every host entry point calls `process::focus_main` before touching a
  register.** `process::resume` unparks; `focus_main` does not.
- **Anything new that makes a waited-for thing happen must wake its object**
  (`%process-wake`): a mutex, a waitqueue token, a channel waiter, the
  console's owner. `process::tell_to_end` wakes as it tells.
- **Never drop a request record of a process that will run again**: it
  resumes expecting a reply on its stack. One told to end is answered with
  nil (`host::withdraw`).
- **`%without-interrupts` puts off a thread's end, not a switch.** What must
  not be interleaved needs a lock, and a lock a form may be abandoned inside
  must let its owner take it again.
- A process's end is put off while any record on its stack is an unwind's
  pause, and while `%interrupts-deferred` is true.
- **A function added to the host loop must be in the debugger's
  `%host-loop-functions`**, or backtraces grow a frame.
- The console is the main process's; a background thread's read waits in
  `%await-console`.
- A world reads only under the directory it was started in, `--root DIR` or
  `--allow-read PATH` (`permitted` in `crates/quokka/src/host.rs`), and
  writes only under `--allow-write DIR`, which also grants reading there.

### CLOS, and code that runs on every call

- **Measure before rewriting**, with the step benchmark for Lisp and
  `sample` or the Lisp profiler (`--features step-profile`) for the machine.
  **Measure wasm warm**, after a few dozen events.
- **On a path that runs per call, write the loop**: the sequence functions
  parse keywords. Use **`eq`, never `eql` or `member`**, on small integers,
  characters and symbols (`eql` is a library call); **`%quotient`, not `ash`
  or `floor`**, to halve a fixnum; a function that calls itself in tail
  position, not `do`, which opens a block and a tagbody.
- **A new standard method on `allocate-instance`, `initialize-instance` or
  `shared-initialize` must join `%standard-initialization-methods`**, or
  every class stops being plain.
- **Never add an `initialize-instance` method to `output-record`**: records
  are plain for `make-instance`.
- A method on one of `%epoch-functions` moves the global epoch; any other
  `add-method` empties only its own function's cache and gives it a new
  generation (slot 14).
- **A cache kept with an epoch reads the epoch before it works out what it
  keeps**, on the branch that works it out, and keeps it with that epoch.
  A generic function's cache is emptied, and an effective method stored,
  only under `%dispatch-lock`, after checking the generation and the epoch
  read before computing (#254). Nothing that can dispatch runs under the
  lock.
- The slot functions compare the instance's wrapper with `%plain-wrapper`
  (and the readers with `%plain-reader-wrapper`) before asking the slot
  protocol; `%note-slot-protocol` forgets both, and so does `ensure-class`
  when it redefines a class (#266). Plainness is a mask of the
  four protocol functions (1 read, 2 write, 4 boundp, 8 makunbound, #227).
- **A write CLOS makes while it brings an obsolete instance up to date is
  the system's**: `%updating-instance` is the instance, and a metaclass
  that watches writes lets it through (#212).
- **`typep` never builds canonical types**; `subtypep` does.
  **`subtypep` remembers answers for specifiers made only of `COMMON-LISP`
  symbols, numbers and characters**, which never go stale (#253 makes the
  premise true); the table of compound ones is emptied when it holds
  `%standard-subtypes-limit` answers, 1,024 (#264).
- **Only `%ratio` makes a ratio**, so every ratio is canonical. The upgraded
  type `(unsigned-byte 8)` is always the one list in `%octet`, compared by
  `eq`.
- **An instance of a redefined class is updated only when a slot is
  touched**: a differential file must read a slot before observing an update.
- The printer sends only instances, structures and conditions to
  `print-object`.

### The display

- **Output records belong to the command loop. Never touch a record from
  another process**: `post-to-command-loop`, `call-in-command-loop`, or build
  detached and post the attach. The exported functions that change the page
  take themselves there (`%in-command-loop`), and a change to a record on
  the page from another process signals (`%check-command-loop`, #234).
- The environment waits only on `%await-event`.
- A record's properties are names, never CSS.
- **Anything new that puts a record on the page during a flush must drop the
  flush memos** (`%flush-memos`). **Text given to a record any way but
  appending goes through `%replace-text`.**
- **The world changes an editor's text by a range, `replace-editor-text`**,
  never by sending the whole text.
- Help while you type finds a name with `find-symbol`, **never `intern`**.
- **A new readtable mutator must set `%readtable-changes`.**
- `scripts/smoke-wasm.mjs` follows `docs/tutorials/tower-of-hanoi.md` and
  `docs/tutorials/rolodex.md` from their own text (`scripts/tutorials.mjs`),
  so an answer printed there is asserted: change the system and the tutorial
  together.
- **A replayed listener form runs while the main process waits for it and
  runs only what the form posts** (`%replay-listener-form`): a form that
  waits for the command loop (`open-layout`, `call-in-command-loop`) was a
  deadlock under `join-thread` (#270).

### Tests and baselines

- **A commit goes in only on the check's exit status** (`if
  ./scripts/check.sh ...; then git commit`), never on a log that was read.
- **A tier-1 differential file** goes in `tier1_cases!` in
  `tests/differential.rs`; its baseline comes from SBCL: `sbcl --script
  scripts/oracle.lisp tests/lisp/NAME.lisp > tests/lisp/NAME.expected`. The
  SBCL is pinned in `scripts/sbcl.pin`.
- **A differential test prints the condition type**, the most specific of
  the CLHS types it is of (the oracle's list, `%reported-condition-types`),
  so a form that errs must signal the type SBCL does. Warnings and the "thread ended" line are in
  `ERRORS`, not the output. A float file binds
  `*read-default-float-format*` to `double-float` first. A file binds no
  `COMMON-LISP` symbol as a variable. A test that runs on both uses `(:use
  :common-lisp #+sbcl :sb-mop #+quokka :quokka-mop)`. Write `#\( #\)` with a
  space between.
- **The ansi-test ratchet**: `tests/ansi/baseline.txt` lists every passing
  test and a run fails if one stops passing. After a change that makes more
  pass, run `ANSI_TEST_UPDATE=1 scripts/ansi-test.sh` and commit the baseline
  and `docs/ansi-test.md`. **A test that expects an error from a form using
  an operator Quokka lacks is never counted as a pass.** A deferred feature
  hides everything else its tests check: when an operator leaves
  `tests/ansi/deferred.lisp`, expect faults elsewhere.
- **The step benchmark** (`tests/steps/`): after a change that makes forms
  cheaper, `STEPS_UPDATE=1 cargo test -p quokka-bootstrap --test steps` and
  commit the baseline.
- Tests that type at a console use `run_compiled_typing`; the phase gates are
  `crates/quokka/tests/gate.rs`, the `quokka-wasm` unit tests,
  `scripts/smoke-wasm.mjs` and `scripts/smoke-browser.sh`. The page's
  storage is `www/worlds.js`, tested by `scripts/storage-test.mjs` and, with
  a tab that dies in a real browser, `scripts/smoke-reload.mjs` (#226).
- **Under GC torture the cold build slices at 50,000 steps** (`BOOT_SLICE`).
  A torture run that grows by minutes is a slice size, or a heap, that grew.

## Who this is for, and how to work with me

Carsten is an experienced programmer but **new to language implementation**. No
prior work on languages, compilers, interpreters or runtimes. Background: Scheme
and Lisp during a CS degree, and a basic Lisp interpreter written in Modula-2 as
a university project — about thirty years ago. Assume the general programming
knowledge is there and the domain knowledge is not.

Quokka is **deliberately a learning exercise**, for Carsten and for other people.
A companion repository, `quokka-book`, will describe the whole design and
implementation as a textbook for anyone who wants to understand how a system
like this works — in the spirit of Tanenbaum's operating systems books.

This changes how to work on the repo:

- **Explain, do not just deliver.** When a design choice is made, say what the
  alternatives were and why this one won. A decision with no recorded reasoning
  is a hole in the book.
- **Name the technique.** When the code uses a known idea — Cheney's algorithm,
  an explicit-control evaluator, a trampoline, NaN boxing, inline caches — call
  it by its name and point at the standard reference (SICP, the GC Handbook,
  Lisp in Small Pieces, the CLHS). Jargon that is named is searchable; jargon
  that is not is a wall.
- **Teach at decision points, not everywhere.** Long explanations belong where
  something is genuinely non-obvious or load-bearing, not on boilerplate.
- **Prefer the comprehensible implementation** when two are close in
  performance. Rule 7 already says this; here it is also a pedagogical rule.
  Where the fast version is genuinely needed, keep the simple one next to it as
  the explanation.
- **Comments say why.** The what is in the code. Chapters get written from the
  why.
- **Stop and explain rather than guess.** If a choice turns on knowledge Carsten
  has flagged as unfamiliar, lay out the options and the consequences and let
  him decide, instead of quietly picking one.

## How work is tracked

**Every development step is a GitHub issue before it is code.** Not an internal
agenda, not a plan that lives only in a chat window — an issue in
`quokka-lisp/quokka-lisp`, so the project survives being put down for a fortnight
and picked up again.

- **One issue per step or decision.** Open it before starting, with the
  background and the options written out. Issue #9 tracks phase 0 and links the
  rest.
- **Discussion outcomes go in the comments.** When a question is worked through
  — why an approach was rejected, what a test turned up, what a constraint
  actually costs — write the conclusion into the issue as a comment. A decision
  argued and then lost to scrollback has to be argued again.
- **Reference the issue in the commit**, and close it from there where it fits.
- **The phase's tracking issue keeps the whole order.** Its Order table
  (#39 for phase 2) gets a row when a step's issue is opened and is marked
  done when it closes; a step that exists only in comments, notes or this
  file is lost to anyone reading the tracker. Steps O–U were missing from
  #39's table until 24 Nov 2026.
- **Labels:** `phase-0`…`phase-8` for stage, `decision` for an open design
  question, and `vm` / `lisp` / `book` / `infra` for area. Milestones mirror the
  phases in `docs/design.md`, each with its gate.
- **A `decision` issue is not closed by writing code.** It closes when the
  reasoning is recorded in `docs/design.md` (and in the book, if it has a
  chapter).

## The book

`book/` holds *The Road to Quokka*, written alongside the system in the spirit of
Tanenbaum's operating systems books. Plain Markdown; `book.toml` lets mdBook
build it as a site, but mdBook is not required for anything and is not in CI.

- **A chapter lands when the thing it describes lands.** Not afterwards from
  memory — the reasoning is the content, and it is perishable.
- **Write from the real questions.** Chapters come out of questions actually
  asked during development, including the ones that revealed a wrong assumption.
  Those are the good ones.
- **Record what a decision cost**, not only what was chosen. A chapter that
  presents the winning option as obvious teaches nothing.
- **Say when something is unbuilt or undecided.** Chapters carry a status note
  rather than pretending. An open `decision` issue and its chapter stay in sync.
- **Every chapter is true of the system as it is, with its history told
  inside it** (#296, 2 Dec 2026). No `*Later:*` notes. When a step changes
  something an earlier chapter describes, grep `book/src` for the names it
  changes and rewrite those passages in the same commit: the present in the
  present tense, and what was there first as a section in the past tense
  (what we built, what it cost, which chapter replaced it). The chapters and
  their order stay. The book-voice skill, *Rewriting a chapter*, has the
  details.
- **Code in the book is real code** from the repo, shortened where it helps but
  never invented.
- **Assume no prior knowledge, including the vocabulary.** A reader may not know
  what a garbage collector, a REPL, a heap, `car` or `cdr` is. Explain a term the
  first time it appears, add it to `book/src/glossary.md`, and never let jargon
  stand unexplained because it feels basic. The jargon is the wall.
- **Every chapter opens with a "Where this fits" note**: what is already
  established, what this chapter adds, and what it unlocks. A reader who cannot
  see the shape of the whole cannot tell why a chapter exists.
- **`book/src/what-has-to-be-built.md` is the map** — the parts of a language
  runtime, and why they are built in that order. When a new chapter changes the
  order or adds a part, update it and the chapter table in it.
- `scripts/check.sh` verifies every chapter in `book/src/SUMMARY.md` exists.

## Rules that must not be broken

1. **Rust below the primitive table, Lisp above it.** Rust provides only the VM: tagged words, heap, GC, image save/load, the bootstrap interpreter, bytecode execution, and host glue. Anything a user could want to change belongs in Lisp. If you are about to add a feature in Rust, check whether it belongs above the line.
2. **WASM on every commit.** Every change must build and pass tests for both native and `wasm32`. `./scripts/check.sh` is what holds this, on your machine, before the commit: it runs the suite under wasmtime and under GC torture. CI does not run those two on a push (Carsten, 25 Nov 2026: the compute-heavy runs are local; CI checks compliance) — it builds both wasm targets, runs a world in Node and in a headless browser, and keeps the two heavy jobs for the "Run workflow" button. The core VM crate has no host dependencies: no `std::fs`, no threads, no wall clock, no networking. Host services are reached through a host interface implemented separately for native and WASM.
3. **Heap references are offsets, never raw pointers.** Store references relative to the heap base so images relocate and the same code runs on 64-bit native and wasm32. Follow the tagged-word scheme in `docs/design.md` (low 3 bits: `xx0` fixnum, `001` cons, `011` heap object, `101` immediate, `111` GC forwarding).
4. **The VM must be able to yield.** The interpreter runs in slices and returns control to its caller (the browser event loop). No unbounded blocking loops in the core. Execution state therefore lives in our heap as explicit frames, never on the Rust call stack — no recursive `eval`. The caller decides when a slice ends by passing a step budget to `run_slice`; the VM has no clock and no yield callback. Slicing must stay semantically invisible: collect on allocation rather than on slice boundaries, and never expose the remaining budget to Lisp. See `crates/quokka-vm/src/slice.rs`.
5. **The tier 0 rule.** Lisp sources for the compiler and core library use only tier 0 of the CL subset: no `loop`, no CLOS, only basic `format`, no `progv`, `load-time-value` or `symbol-macrolet`. The phase 0 interpreter only needs to support tier 0.
6. **Common Lisp semantics.** Quokka is a CL subset (a Lisp-2), not a new dialect. Where Quokka implements a CL feature, behaviour must match SBCL. Quokka-specific extensions go in their own packages, never in `COMMON-LISP`.
7. **Stay comprehensible.** The whole system should be readable by one person. That comes from keeping the codebase small and its concerns separate: Rust only below the primitive table (rule 1), each crate one thing (the machine, the cold build, a host), and clear code over clever code. Keep dependencies few and permissively licensed. `unsafe` is forbidden for the workspace (`Cargo.toml`); if it is ever needed it arrives at one place, with a comment explaining why it is sound.

   **There is no line limit, and none is to be proposed** (Carsten, 25 Nov 2026, #89). There was one — 15,000 lines of Rust, a number made up in the first design sketch — and it was raised twenty-one times. A count cannot tell code that earns its place from code that does not; judgement can. Do not report line counts as a cost, argue a design from them, or trim explanation to save them.

   **Tests live in directories of their own.** A source file is what someone reads to understand how the system works; a test is evidence that it does. A `#[test]` outside the two directories in *Where tests live* fails the build (`scripts/check-test-placement.sh`).
8. **Licence.** MIT. Do not add dependencies or copied code with incompatible (e.g. copyleft) licences.
9. **Primitives are bounded.** A step budget only bounds time if a single step is short, and once control is inside a Rust primitive nothing can interrupt it. Every primitive must either complete quickly or be chunked so it can be resumed across slices. A primitive whose cost grows with the size of its argument — sorting, searching, big-number arithmetic, hashing a large string — needs a plan for this before it is added.
10. **No input may panic the machine.** Not Lisp, however hostile, and not an image, however made (#88, #99). A panic is a bug in the VM, never an answer: an input the machine cannot handle is an `EvalError` or an `ImageError`. `no_primitive_panics_on_any_argument` in `unit/boot.rs` calls every primitive with every pairing of a palette of arguments and verifies the heap afterwards; a new primitive is covered by it without being listed.

## Testing

- **Differential tests:** `tests/lisp/*.lisp` are ordinary Common Lisp. The same file runs on Quokka interpreted and Quokka compiled (in a world `boot::build_image` built), each natively and under wasmtime, and on SBCL, and all must agree — Quokka against SBCL catches *we implemented Lisp wrong*, native against wasm32 catches *the VM differs by target*, interpreted against compiled catches *the compiler and the interpreter disagree* (#38). In the compiled leg each form is compiled and run before the next is read, and a compile error counts as `!! error`. SBCL is the oracle, not a build dependency: without it that leg skips and says so. A file must not depend on bignums, print a function, or test anything the standard leaves unspecified; `tests/lisp/README.md` says why.
- **Rust tests:** unit and property tests for tagged words, the heap, the reader and the GC.
- **GC torture mode:** a build or runtime flag that collects on every allocation. Run it in CI.
- **WASM:** run the same tests under wasmtime (WASI) and in a headless browser.
- Before Quokka has file hosts, Lisp source files are loaded through a single host primitive (`std::fs` natively, WASI in WASM tests, bundled files in the browser).

## Where tests live

Two directories with confusingly similar names, and they are different things
rather than a duplication:

| | | |
| --- | --- | --- |
| `crates/*/src/unit/` | **unit tests** | Pulled into their module by `#[cfg(test)] #[path = "unit/<name>.rs"] mod tests;`, so each file is still a child of what it tests and **sees private items**. That is why they are a separate *file* and not a separate crate: a separate crate reaches only the public API, and making `TABLE`, `Vm`'s fields and the heap's internals public to allow that would widen the public surface — which is itself part of what a reader has to understand. |
| `crates/*/tests/` | **integration tests** | Cargo's own directory, compiled as a separate crate that reaches **only the public API**. That is the point of it: `differential.rs` drives the whole system through its public entry points alone — `run_forms` for the interpreted leg, `boot::build_image`, `image` and `vm::eval_source` for the compiled one — exactly as a host does. |

They are not merged, and the directory that could be renamed was. `src/unit/`
was `src/tests/` until two directories called `tests` in one crate proved
confusing to read. The integration test could technically move in beside the
unit tests, since it happens to use a single public function — but that would
give up the only check that the public entry point is sufficient on its own.

## Proposed layout (adjust if a better one emerges, and update this file)

```
crates/quokka-vm         the machine: tagged words, heap, GC, bytecode VM, primitives, images, host
                         protocol (no host dependencies, and no interpreter — #29)
crates/quokka-bootstrap  the cold build: Rust reader, tree-walking interpreter, build_image;
                         and the whole-system tests (tests/differential.rs)
crates/quokka            the `quokka` program (#51), one concern a file: `main.rs` the command
                         line, `host.rs` what a world may ask of this machine, `world.rs`
                         running, building, rebuilding and saving one, `bootstrap.rs` the
                         bootstrap REPL
crates/quokka-wasm       the browser host: loads a world and runs it in slices (#84); the environment page
                         (www/index.html, renderer.js, sexp.js) and the dev console (www/console.html)
lisp/                    Lisp sources: the prelude and compiler (tier 0), the library (tier 1)
tests/lisp/              differential test files
docs/design.md        the design
book/                 The Road to Quokka, written alongside the system
scripts/check.sh      everything CI runs and the two heavy runs it does not, in one command
.github/workflows/    CI: native, GC torture, both wasm targets, rustdoc, SBCL oracle
```

## Commands

**`docs/manual.md` is the developer manual for people** (#49): starting,
building, rebuilding, testing, adding things. When a step changes a command, a
REPL flag, a file list or a test name, change the manual in the same commit.

`./scripts/check.sh` runs everything CI runs **and the two heavy runs CI
leaves to it**: the whole suite under GC torture and again under wasmtime.
Use it before every commit — it is the only thing that honours rule 2 now.
It takes about fifteen minutes with wasmtime installed, so run it in the
background. GC torture and the tests under wasmtime run side by side, each
into logs under `target/check/` shown when all are done; under torture each
test binary runs in a cargo of its own (`torture--lib.log`,
`torture--test-differential.log`, ...). **Under torture the cold build slices
at 50,000 steps** (`BOOT_SLICE` in `boot.rs`, as `SLICE` in
`differential.rs`): torture collects and verifies the heap at every slice's
end, and at 2,000 one build took 25 minutes, the check about 100 (2 Dec 2026).
A torture run that grows by minutes is a slice size, or a heap, that grew. The tests under wasmtime go through `scripts/wasi-test-runner.sh`,
which deals them out to a wasmtime per core: WASI has no threads, and in one
process that step alone was six minutes.

**Tests run optimised** (`[profile.test]` in the workspace `Cargo.toml`), because
the time goes into *running* them rather than compiling them: this is an
interpreter booting a six-hundred-line prelude dozens of times, and a debug
build made that eight times slower. `cargo build` and the REPL keep the
ordinary unoptimised profile.

**Honour its exit code.** Piping it through `grep` for the success line hides a
failure, because `grep | tail` exits 0 whether or not `grep` matched, and an
`&&` chain then carries on to the commit. That exact mistake pushed a
formatting failure to CI. Run it as:

```bash
if ./scripts/check.sh > /tmp/check.log 2>&1; then echo ok; else tail -40 /tmp/check.log; fi
```

| What | Command |
| --- | --- |
| Everything, before a commit | `./scripts/check.sh` — what CI runs, plus GC torture and the tests under wasmtime, which CI runs only on request |
| Build (native) | `cargo build --workspace` |
| Test (native) | `cargo test --workspace` |
| Run a world | `cargo run --release -p quokka -- world.qi` — **this is Quokka**: every form read, evaluated and printed by the world's own Lisp (#47); `:save FILE` saves the world between forms (#51); `quokka` with no world refuses |
| Bootstrap REPL | `cargo run -p quokka -- bootstrap` — the tier-0 interpreter, prompt `boot>`; `--compile` compiles each form with the bootstrap compiler, `--show-code` also prints the instructions |
| Compile a file | `cargo run -p quokka -- bootstrap --compile-file lisp/prelude.lisp` — compiles and verifies every form, installing none of it (see `boot::compile_source`) |
| Build a world (the cold build) | `cargo run --release -p quokka -- build world.qi [SRC...]` — builds the **compiled** world (`boot::build_image`), runs any sources through it, writes it |
| Rebuild a world | `cargo run --release -p quokka -- rebuild world.qi rebuilt.qi` — from the repo root; the world recompiles itself from the files on disk (#48) |
| GC torture | `cargo test -p quokka-vm -p quokka-bootstrap --features quokka-vm/gc-torture` — collects at every mutation boundary and verifies the heap afterwards |
| Step benchmark | `cargo test -p quokka-bootstrap --test steps` — fails if a form in `tests/steps/forms.txt` costs more steps than `tests/steps/baseline.txt`; `STEPS_UPDATE=1` writes the baseline (#169) |
| Differential tests | `cargo test -p quokka-bootstrap --test differential` (Quokka) · `./scripts/oracle.sh` (SBCL) |
| Regenerate a baseline | `cargo run -p quokka -- bootstrap --run tests/lisp/NAME.lisp > tests/lisp/NAME.expected` |
| Build for the browser | `cargo build -p quokka-vm -p quokka-wasm --target wasm32-unknown-unknown` |
| Test under WASI | `CARGO_TARGET_WASM32_WASIP1_RUNNER="wasmtime --dir=. --dir=$PWD" cargo test -p quokka-vm -p quokka-bootstrap --target wasm32-wasip1` |
| Browser bundle | `wasm-pack build crates/quokka-wasm --target web --out-dir www/pkg` |
| A world for the browser | `cargo run --release -p quokka -- build crates/quokka-wasm/www/world.qi` — the page fetches it; the browser carries no interpreter (#84) |
| The world an exported page starts from | `cargo run --release -p quokka -- build --application crates/quokka-wasm/www/application.qi` — a world without the environment (#329) |
| Serve the environment | `python3 -m http.server -d crates/quokka-wasm/www 8080` — `/` is the environment (phase 4), `/console.html` the dev console; the built-in browser's preview config in `.claude/launch.json` serves with caching off |
| The environment, one command | `scripts/environment.sh [--no-build] [PORT]` — builds the world and the bundle, serves them uncached (port 8080), opens the page |
| Format and lint | `cargo fmt --all` · `cargo clippy --workspace --all-targets -- -D warnings` |
| Test placement | `./scripts/check-test-placement.sh` — rule 7: no `#[test]` outside the test directories; also prints each crate's size |
| Docs | `RUSTDOCFLAGS='-D warnings' cargo doc --workspace --no-deps --open` |
| Preview the book | `mdbook serve book --open` (needs `cargo install mdbook`; optional) |

`quokka` is a native host and is deliberately **not** built for wasm32.

### Toolchain gotcha

`rust-toolchain.toml` pins a Rust version (1.95.0; to move it, change the line and fix what the new compiler reports, in one commit) and the two wasm targets, but it is only read
by the **rustup shim** (`~/.cargo/bin/cargo`). A Homebrew or distro `cargo`
earlier on `PATH` ignores it and has no wasm32 `std`, which fails the wasm legs
with a misleading "can't find crate for `core`". `scripts/check.sh` puts the
rustup toolchain first on `PATH` itself, so prefer it over bare `cargo`.

Optional, not required to build: `wasmtime` (runs the WASI tests — without it
`check.sh` builds that leg only; with it, the leg also loads a natively built
image on wasm32, #84), `wasm-pack` (bundles the dev console) and
`sbcl` (the differential-test oracle).

## Working agreements

- Do not silently change a design decision. If the code needs something the design does not cover, or contradicts it, stop and raise it, and propose an update to `docs/design.md`.
- **Run `./scripts/check.sh` to green before every commit, and commit a coherent piece of work, not each step of it** (Carsten, 25 Nov 2026). CI no longer runs GC torture or the tests under wasmtime on a push, so the local check is the only gate for those; and each commit costs a sixteen-minute check and a CI run, so a day of fifteen small commits is a day of waiting. Keep a commit to one phase. Each phase ends at a demonstrable gate (see the roadmap in `docs/design.md`); don't start work belonging to a later phase without asking.
- **Edit source with the Edit tool or a plain string replacement, never a regular expression.** On 21 Nov two `python3 -` scripts that located a block with `re.search(..., re.S)` and nested lazy repeats such as `(?:.*?\n)*?` hit catastrophic backtracking. Each ran at 100% of a core for over a day, orphaned after their command timed out, holding day-old copies of `vm.rs`, `boot.rs` and `main.rs` that they would have written back over later work had the search ever finished. If an exact string does not match, stop and read the file rather than widening the pattern.
- **A commit message never credits Claude.** No `Co-Authored-By: Claude` trailer, no "Generated with Claude Code" line, in commits or pull requests. GitHub reads the trailer as a contributor; 19 commits carried one between 22 and 25 Nov 2026 and `main` was rewritten to remove them. A `commit-msg` hook in `.git/hooks` refuses such a message, but hooks are not cloned, so the rule is here too.
- **A command moved to the background is not finished.** When one times out and is backgrounded, confirm its processes have exited (or kill them) before moving on, and especially before running anything else that writes the same files.
