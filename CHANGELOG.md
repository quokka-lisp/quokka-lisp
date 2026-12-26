# Changelog

What Quokka can do today, what it cannot do yet, and how it got here, phase
by phase with the newest first. Each phase ends at a gate, something that can
be shown working, and each was tracked by an issue that links its steps. The
plan for the phases still to come is the roadmap in
[`docs/design.md`](docs/design.md), and the reasons behind every step are told
in [the book](book/README.md).

## What exists today

| | |
| --- | --- |
| **Tagged values** | one 64-bit word per object; fixnums, conses, heap objects, immediates |
| **Heap** | object headers, bump allocation, a soft limit and a hard ceiling |
| **Garbage collector** | Cheney's copying collector, with a torture mode that collects at every opportunity and verifies the heap afterwards |
| **Rooting** | holding a value across a collection is a **compile error**, not a convention |
| **Reader** | in Rust for the bootstrap: lists, dotted pairs, symbols, fixnums, strings, characters, vectors, keywords, `quote`, backquote, nested comments; **and in Lisp** for everything a built world reads — driven by a readtable (`set-macro-character`, `#` dispatch), reading `pkg:sym` and `pkg::sym` through `*package*`, from string input streams |
| **Printer, in Lisp** | `prin1`, `princ`, `print`, `write` and their `-to-string` forms, with package prefixes and `\|...\|` escapes by SBCL's measured rules; every standard `*print-…*` variable, `*print-readably*`, shared and circular structure as `#1=`/`#1#` under `*print-circle*`, and `with-standard-io-syntax` |
| **Output** | `*standard-output*` writes to the console through a host request; string output streams and `with-output-to-string` |
| **`eval` and `load`** | `eval` compiles and calls — a built world never interprets; `load` reads a file through the host or a stream; the read-eval-print loop itself is Lisp; `compile`, and compiler macros the compiler applies |
| **The warm rebuild** | `quokka rebuild`: a running world reads its source from disk with its own reader, compiles it with its own compiler in two passes, replaces every function, and proves it did |
| **Evaluator** | an explicit-control machine — no recursive `eval`, so it can stop and resume, and Lisp recursion costs heap rather than Rust stack |
| **Tail calls** | eliminated, so recursive loops run in constant space |
| **Closures** | `lambda`, lexical scope, captured environments |
| **Special operators** | **all 25 of Common Lisp's** — 22 in tier 0, which the interpreter runs; `progv`, `load-time-value` and `symbol-macrolet` in tier 1, compiled only, with macros that see their lexical environment through `&environment` |
| **Macros** | `defmacro` with full lambda lists, backquote, `gensym`, `macroexpand`, and `macrolet` for lexical ones |
| **Lists, loops, equality** | `dolist`, `dotimes`, `do`, `case`, `destructuring-bind`, `return`; `mapcar` and its five relatives, `assoc`, `subst`, `union`, `nconc`, `last`; `eql`, `equal`, `equalp` — CLHS chapters 5, 6 and 14, in Lisp |
| **Sequences** | `find`, `position`, `count`, `remove`, `substitute`, `remove-duplicates`, `search`, `mismatch`, `map`, `reduce`, `every`/`some`, `fill`, `replace`, `subseq`, `concatenate`, a stable merge `sort` — CLHS chapter 17, on lists, vectors and strings alike, each written once over one iteration macro |
| **Strings and characters** | `char=` and `char-equal` families with any number of arguments, the twelve string comparisons with ranges, `string-upcase`/`-downcase`/`-capitalize`, `string-trim`, `char`/`schar` — CLHS chapters 13 and 16 |
| **`format`** | basic `format`: `~A` `~S` with padding, integers in any radix with grouping and signs, `~C`, `~P`, `~*`, conditionals `~[`, iteration `~{` with `~^`, case conversion `~(`, `~?`, and `formatter` — control strings parsed to a tree, then run |
| **Integers of any size** | bignums: arithmetic, comparison, `truncate`/`floor`/`ceiling`/`round`, `gcd`, `expt`, `isqrt`, and `ash`/`logand`/`logior`/`logxor` on two's complement — the representation and the fixnum boundary in Rust, the algorithms in Lisp, with the fixnum fast path untouched |
| **Floats** | IEEE doubles, the one float format: read and printed as SBCL does (the shortest digits that read back, from Rust), `+ - * /` and exact comparison across fixnums, bignums and floats, `floor` and its family, `decode-float` and kin, `sqrt`, `exp`, `log`, the trigonometric and hyperbolic functions (the same bits on every target, from `libm`), `format`'s `~F ~E ~G ~$`; overflow and division by zero signal errors, as in SBCL |
| **Ratios** | `(/ 1 3)` is `1/3`, always in lowest terms, exact in arithmetic with integers and contagious to floats; `rationalize` as SBCL's ([#59](https://github.com/quokka-lisp/quokka-lisp/issues/59)) |
| **Lambda lists** | `&optional` and `&key` with default forms and supplied-p, `&rest`, `&aux`, `&body`, and destructuring in macros |
| **Keywords** | `:foo` evaluates to itself and is a different symbol from `foo` — two-sevenths of a package system, on purpose |
| **Vectors and strings** | `#(1 2 3)`, `aref`, `length` and `elt` over lists, vectors and strings alike; a string written in source is **read-only**, so a literal cannot be edited by accident ([#26](https://github.com/quokka-lisp/quokka-lisp/issues/26)) |
| **Arrays** | all of CLHS 15: any number of dimensions (`#2A((1 2) (3 4))`), fill pointers, `vector-push-extend`, adjustable and displaced arrays, bit vectors (`#*1011`) and the bit operations; a non-simple array is a header Rust's `aref` follows ([#67](https://github.com/quokka-lisp/quokka-lisp/issues/67)) |
| **Hash tables** | any object as a key: by content where it has one, otherwise by address, with the collector marking a table stale as it moves the keys |
| **`setf`** | `(setf (aref v i) x)`, `(setf (gethash k h) v)` — pulled forward into tier 0 so that mutation could be tested against SBCL; in the library, **places anyone can define** (`defsetf`, `define-setf-expander`, `get-setf-expansion`) and the macros that update them, `incf`, `decf`, `push`, `pop`, `pushnew`, `rotatef`, `shiftf`, `psetf`, each subform evaluated once, left to right |
| **Conditions and restarts** | all of CLHS 9, in Lisp: `define-condition`, `signal`, `error`, `warn`, `cerror`, `handler-bind`, `handler-case`, `restart-case`, `invoke-restart`, `check-type` with `store-value`; the machine's own errors are signalled through the same code at the point they happen, so `(handler-case (car 5) (type-error (c) (type-error-datum c)))` answers `5`, as in SBCL ([#125](https://github.com/quokka-lisp/quokka-lisp/issues/125), [`docs/conditions.md`](docs/conditions.md)) |
| **Types** | `deftype`, `typep`, `typecase`, `coerce`, and a `subtypep` that answers by asking whether one type minus the other is empty |
| **CLOS** | classes, generic functions with every standard method combination and `define-method-combination`, `change-class`, instances updated when their class is redefined, `print-object`, and the introspective part of the metaobject protocol in package `QUOKKA-MOP`, after AMOP ([#124](https://github.com/quokka-lisp/quokka-lisp/issues/124), [`docs/clos.md`](docs/clos.md)) |
| **Definitions that keep their source** | every `defun`, `defmacro`, `defclass` and the rest evaluated in a world keeps its form, its text with the comments above it, and its earlier versions; `who-calls`, `who-macroexpands`; redefining a macro marks what used it stale, and `recompile-stale-definitions` recompiles them; a name used and never defined draws a warning when the file or the listener entry ends ([#55](https://github.com/quokka-lisp/quokka-lisp/issues/55), [`docs/definitions.md`](docs/definitions.md)) |
| **Frames and the debugger** | every call frame keeps its arguments, so a backtrace shows `(BROKEN 10)` and a frame can be run again; the terminal debugger follows SBCL's, with restarts by number, `backtrace`, `list-locals`, `source`, `restart-frame` and `return`; in the browser it is in the listener and, on request, in a tile, where a call's function is edited and the call made again; a misspelt name is offered the nearest defined ones ([#130](https://github.com/quokka-lisp/quokka-lisp/issues/130), [#131](https://github.com/quokka-lisp/quokka-lisp/issues/131), [`docs/debugger.md`](docs/debugger.md)) |
| **Processes and channels** | green threads in one world, preempted at the end of a slice, with SBCL's `sb-thread` interface in package `QUOKKA-THREAD`: `make-thread`, `join-thread`, mutexes, wait queues; and Go's channels, `send`, `receive`, `select` and `spawn-task` ([#34](https://github.com/quokka-lisp/quokka-lisp/issues/34), [`docs/processes.md`](docs/processes.md)) |
| **Streams** | string streams, console streams for output, input and errors, two-way streams, and Gray streams (SBCL's `SB-GRAY` names in `QUOKKA-GRAY`), so a program can make a stream of its own class |
| **Presentations and commands** | a value on the screen that knows what it stands for (`present`, `with-output-as-presentation`, `define-presentation-type`); `define-command` for a viewer class or a presentation type, shown as frame buttons, keys, a right-click menu and a command line; `define-viewer` and `open-viewer`, each viewer in a tile; events as objects, which a viewer handles by methods on their class and which tell the page what to send; every part of the screen reached from the keyboard; tables whose columns the page sizes (`formatting-table`, [#301](https://github.com/quokka-lisp/quokka-lisp/issues/301)); fields bound to places, checked by their presentation types, and forms of them (`text-field`, `accepting-values`, [#302](https://github.com/quokka-lisp/quokka-lisp/issues/302)); commands that take an object after their viewer, from a row's button, a menu or the command line, and ask first with `:confirm` ([#303](https://github.com/quokka-lisp/quokka-lisp/issues/303)); layouts of named slots that viewers open into (`define-layout`, `open-viewer :slot`, [#304](https://github.com/quokka-lisp/quokka-lisp/issues/304)); output drawn again only when it changed (`updating-output`, [#299](https://github.com/quokka-lisp/quokka-lisp/issues/299)); themes, light, dark or as the system prefers; the inspector ([#199](https://github.com/quokka-lisp/quokka-lisp/issues/199), [#242](https://github.com/quokka-lisp/quokka-lisp/issues/242), [#241](https://github.com/quokka-lisp/quokka-lisp/issues/241), [`docs/display.md`](docs/display.md)) |
| **Files** | `open`, `with-open-file`, `probe-file`, `delete-file`, `rename-file` and character file streams, on the image host: files kept in the world's heap, so a snapshot keeps them; a string names a file, in the browser and the terminal alike; *Upload File* and *Download File* in the browser's listener ([#306](https://github.com/quokka-lisp/quokka-lisp/issues/306)) |
| **Stores and journals** | classes whose instances live in a store, changed inside transactions that are journalled; `store-undo`, which reverses a store's last transactions and survives a reload, since replay rebuilds the history from the values it overwrites ([#305](https://github.com/quokka-lisp/quokka-lisp/issues/305)); a world in the browser keeps two snapshots and two journals: every listener form with the host's answers, evaluated again on a reload, and the transactions commands make; a form not run again comes back marked; the system's own definitions keep their source text in the image ([#145](https://github.com/quokka-lisp/quokka-lisp/issues/145), [#209](https://github.com/quokka-lisp/quokka-lisp/issues/209), [#219](https://github.com/quokka-lisp/quokka-lisp/issues/219)) |
| **Help while you type** | in every Lisp editor: history on Up, Tab and Enter indent as SLIME does and Tab completes on a line already indented, matching and unmatched delimiters marked, and Alt-. on a name opens its definition ([#200](https://github.com/quokka-lisp/quokka-lisp/issues/200)–[#203](https://github.com/quokka-lisp/quokka-lisp/issues/203), [#322](https://github.com/quokka-lisp/quokka-lisp/issues/322)) |
| **The definition editor** | one definition's text in an editor of its own, opened by *Edit*, `ed` or *New Definition*; Cmd-Enter installs it by running it in the listener, read in the definition's package, journalled and replayed like any form; *Revert*, a title that says when the text is edited or the world has a newer version, and *Close* that asks first ([#324](https://github.com/quokka-lisp/quokka-lisp/issues/324)); a browser of packages and their definitions by kind ([#325](https://github.com/quokka-lisp/quokka-lisp/issues/325)); a person's package as one text, with a margin naming each definition and its version, whose install runs only what changed, removes what was taken out and keeps the text's order ([#334](https://github.com/quokka-lisp/quokka-lisp/issues/334)); desktops, one per task, with a strip to switch between them and a desktop made from a layout template ([#326](https://github.com/quokka-lisp/quokka-lisp/issues/326)); help on F1, every command and every key, made from the commands themselves ([#335](https://github.com/quokka-lisp/quokka-lisp/issues/335)); systems, *New System* and *Start Application*, and arguments typed on the command line ([#327](https://github.com/quokka-lisp/quokka-lisp/issues/327)); tiles resized by dragging the gap between them ([#337](https://github.com/quokka-lisp/quokka-lisp/issues/337)); commits of a system's definitions, rolling back to one, named save points of the whole world, and a history viewer that lists them ([#328](https://github.com/quokka-lisp/quokka-lisp/issues/328)); a system exported as files, with the values of the variables marked for it and never a private object ([#329](https://github.com/quokka-lisp/quokka-lisp/issues/329)) |
| **`loop` and a book's first needs** | `loop` ported from MIT LOOP as SBCL has it, `random`, `get-universal-time` and `time`, `documentation`, `y-or-n-p`, `~T` ([#146](https://github.com/quokka-lisp/quokka-lisp/issues/146)) |
| **The display** | output records with identities, viewers that redraw by reconciliation, a command loop that reads the page's events, the listener as live text, and pictures (`with-drawing`, `draw-rectangle*` and kin, `with-translation`, `with-scaling`) sent as SVG; all in Lisp, in packages `QUOKKA-UI` and `QUOKKA-ENV` ([#134](https://github.com/quokka-lisp/quokka-lisp/issues/134), [`docs/display.md`](docs/display.md)) |
| **`defstruct`** | all of CLHS 8: a structure is an object of its own type, printed as `#S(...)` and read back; `:include`, BOA constructors, `:conc-name`, `:type list`/`vector`, `:print-function`, slot options (#73) |
| **Special variables** | `defvar`, `defparameter`, and dynamic binding by `let`, `let*` and parameters — the first of tier 1, in a library the compiled world loads; shallow binding, undone however a binding is left |
| **Packages** | `defpackage` with all its options, `in-package`, `*package*`, `intern` and `find-symbol` with their statuses, `export`/`unexport`, `use-package`/`unuse-package`, `import`, `shadow`, `unintern`, `delete-package`, `rename-package`, `do-symbols` and `with-package-iterator`, nicknames; name conflicts are refused; `COMMON-LISP` holds all 978 standard names, Quokka's internals live in `QUOKKA` — Lisp objects in the library, adopted from the system's symbol table after the build, and read and printed with prefixes |
| **Strings, packed** | a constant string of Latin-1 characters takes one byte a character, not eight; the image shrank from 478 KB to 254 KB ([#44](https://github.com/quokka-lisp/quokka-lisp/issues/44)) |
| **Multiple values** | `values`, `multiple-value-bind`, `multiple-value-call`, `multiple-value-prog1` — and every form that should pass them through does |
| **A prelude** | [`lisp/prelude.lisp`](lisp/prelude.lisp): `defun`, `when`, `unless`, `cond`, `and`, `or`, `setf`, `defstruct`, `handler-case`, the list and sequence functions — about nine hundred and fifty lines of **Lisp**, compiled into the binary and interpreted by the cold build |
| **A bytecode VM** | forty opcodes, a contiguous operand stack in the heap, and a **verifier** that checks stack depth, jump targets and constant indices once at load — the same bargain the JVM makes |
| **A compiler, in Lisp** | [`lisp/compiler/compile.lisp`](lisp/compiler/compile.lisp): tier-0 Common Lisp that compiles **every special operator**, the prelude, and **itself** — and refuses what the interpreter refuses, so the two agree on what a program is |
| **Images** | the whole heap to a file and back, *including a computation stopped in mid-air*. Saving is `to_le_bytes` and loading is the inverse, with no pointer patching, because rule 3 made references word indices rather than addresses |
| **A compiled world** | `quokka build` builds an image in which the prelude, every macro and the compiler are bytecode, and a scan of the whole heap proves nothing interpreted is left; `--image` compiles every form with the image's own compiler and never uses the interpreter |
| **Host requests** | a program asks the outside world for something by leaving a request in the heap and blocking; the host answers between slices, at once or when a browser Promise resolves. An image saved while a request is waiting reloads still waiting. The first request is `%read-source` |
| **REPL** | in a terminal, `quokka WORLD.qi` runs a compiled world in its own Lisp, with the debugger when its input is a terminal, and `:save` saves it; `quokka rebuild` rebuilds one; `quokka bootstrap --compile` uses the bootstrap compiler, `--show-code` prints the instructions first. In the browser, the environment page with its listener, and the older dev console beside it |

756 tests, green on native, under wasmtime, and with the GC torture mode on.
Seventy-seven Common Lisp files produce byte-identical output on Quokka and
SBCL: seventeen on Quokka interpreted, compiled and under WebAssembly,
sixty more of tier 1 compiled only, and all seventy-seven again in a world
that has rebuilt itself. Phase 3's gate is a test that types a session at the
real `quokka` program, phase 4's drives the page in Node and in a headless
Chrome, and those of phases 5 to 7 follow the Hanoi and the Rolodex tutorials
from their own text. Everything
above the primitive table is Lisp.

## What does not exist yet

**Tier 2.** Tier 1 is complete and measured against ansi-test, the Common
Lisp conformance suite: 16,772 of 18,481 tests in the eighteen groups it runs
pass; one fails (SBCL's own `#A((0 2) T)` syntax), 481 run out of time (tests
that draw tens of thousands of random numbers), and the rest wait for features
of later tiers or agree with SBCL
([`docs/ansi-test.md`](docs/ansi-test.md) has the table; #60, #82, #125, #204).
The first world is still built by the interpreter, which is the cold build,
and is then rebuilt by itself.

No single-floats or complex numbers, no pretty printer and no pathnames:
files are on the image host only, named by strings, and only of
characters.

Images, sound and a frame clock for games are phase 8, which was phase 7
until 4 Dec 2026 ([#323](https://github.com/quokka-lisp/quokka-lisp/issues/323);
[`docs/design.md`](docs/design.md), *Roadmap*). Speed is measured but not yet where we want it: a key at the
Tower of Hanoi puzzle takes about 14 ms in the browser against a target of 4
([#169](https://github.com/quokka-lisp/quokka-lisp/issues/169)).

## Phase 7: the environment, 26 Dec 2026

Phase 7, *the environment*
([#333](https://github.com/quokka-lisp/quokka-lisp/issues/333)), builds what
a person needs to write a program larger than a few forms inside the world:
an editor of definitions, a browser to find them, desktops, systems, history,
export and file sync. Its gate is the Tower of Hanoi and the Rolodex
tutorials run as written, in full, and it is met
([#332](https://github.com/quokka-lisp/quokka-lisp/issues/332)): the smoke
test follows both from their own text, giving every command, typing every
form and comparing every answer with the one the tutorial prints, through
*New System*, a commit, a roll back, *Start Application* and an exported page
that is opened and used. On the way eight mistakes in the tutorials were
corrected; a list or a symbol dragged into a Lisp editor is written there
with a quote; and the inspector shows a number as itself and its class
([#274](https://github.com/quokka-lisp/quokka-lisp/issues/274)).

- **A key costs the same in a long text**
  ([#309](https://github.com/quokka-lisp/quokka-lisp/issues/309)). The page
  sends what changed in an editor, not its whole text: a key in a text of
  100,000 characters takes 4.7 ms in the browser where it took 81. A world
  saved before this still gets whole texts.
- **An exported page keeps its user's data**
  ([#344](https://github.com/quokka-lisp/quokka-lisp/issues/344)). The
  objects in the program's journalled stores stay in the browser, and a newer
  version of the page finds them. A second tab takes over from the first,
  which says so, and what a version cannot read is left for one that can.
- **A system's home on the disk**
  ([#330](https://github.com/quokka-lisp/quokka-lisp/issues/330)). In the
  terminal, `set-system-home` names a directory, a commit writes the packages
  that changed there, and `read-system-home` installs what was changed in the
  files, definition by definition, with a definition changed on both sides
  shown as a conflict. What stands between definitions stays byte for byte.
  A world writes only where `--allow-write DIR` lets it, and there only
  visible `.lisp` files. A definition moved to another file inside a `progn`,
  or wrapped in an `eval-when`, stays in the world, and a method written in a
  system's package belongs to that system, whoever's function it is for, so a
  commit has it ([#345](https://github.com/quokka-lisp/quokka-lisp/issues/345)).
- **An editor of one definition**
  ([#324](https://github.com/quokka-lisp/quokka-lisp/issues/324)). *Edit* in
  the inspector, *Edit Definition* on a definition, `(ed 'name)` and *New
  Definition* in the listener's bar open a definition's text in an editor of
  its own. Cmd-Enter, or Ctrl-Enter, installs it: the text runs as a listener
  entry, read in the definition's package without moving the listener there,
  so an install is journalled, replayed after a reload and debugged in the
  listener like any form typed there. The editor says which version it made,
  its title says *edited* while there are changes not installed and when a
  newer version came from elsewhere, *Revert* takes the installed text, and
  *Close* asks first through a new platform hook, `viewer-close-question`.
- **The browser** ([#325](https://github.com/quokka-lisp/quokka-lisp/issues/325)).
  *Browser* in the listener's bar, or `(quokka-env:browse)`, lists the
  world's packages, a person's first, and the chosen package's definitions
  under a heading for each kind, in the package's order. Pressing one
  shows it in the inspector; *Edit* and *Add Definition* open the editor.
  Choosing the system's `COMMON-LISP`, nine hundred rows, first cost ten
  seconds in a browser tab, nearly all of it matching every new row against
  every old one; a key on the column brought it to about one.
- **A package as text** ([#334](https://github.com/quokka-lisp/quokka-lisp/issues/334)).
  *Open as Text* shows a person's package as the file it would be, with a
  margin naming each definition and its version and marking the ones
  changed. *Install* runs only the definitions that are new or changed, as
  one listener entry, removes a definition whose stretch was taken out,
  after asking, and puts the package in the text's order. A definition now
  keeps its place in its package when it is changed.
- **Desktops** ([#326](https://github.com/quokka-lisp/quokka-lisp/issues/326)).
  A strip above the tiles names the desktops, one per task, each with its
  own tiles, zoom and focus: its buttons show a desktop, `+` opens a new
  one with a listener, F8 and Shift-F8 go round them, and *Close Desktop*
  closes the one shown after asking about unsaved work. `open-desktop
  :layout` makes a desktop from a layout template, and an inspector goes
  into a `:tools` slot by itself (`viewer-preferred-slot`). Switching
  saves the shown desktop's state and loads the next one's, so nothing
  that works on one surface changed; the desktops are kept across a
  reload.
- **Help** ([#335](https://github.com/quokka-lisp/quokka-lisp/issues/335)).
  F1, a *Help* button at the end of the command line, or *help* typed on
  it opens a tile listing every command, grouped by what it applies to,
  with its keys and what it does, and then every key. The commands come
  from the table of commands, so one a person defines is listed at once;
  `define-command` takes a command's description from its body's
  documentation string. The keys editors handle are a written table, which
  a test holds to the editors' own.
- **A full heap a primitive finds is told in the reserve** ([#336](https://github.com/quokka-lisp/quokka-lisp/issues/336)).
  A `make-array` refused for a full heap was told without the reserve an
  allocation past the limit gets, and at some heap sizes the condition's
  report filled the heap again after the top level had let the form go,
  which stopped the machine. The help's few hundred words moved a test
  onto such a size.
- **Systems** ([#327](https://github.com/quokka-lisp/quokka-lisp/issues/327)).
  `define-system` names a program's packages, its main view and its
  layout; a package is in one system, and naming it in a second is an
  error whose `continue` moves it. *New System shop* makes a package and a
  system in one listener entry and opens the package's definition;
  *Start Application* opens the main view on a desktop of the system's
  own. The browser has a first column of systems, then *other packages*
  and *the system*. The command line takes typed arguments, after CLIM's
  `accept`: a string, or any type with a `parse-input` method, typed after
  the command's name or on the next line, with a refusal said on the line.
- **Tiles resized by dragging the gap between them** ([#337](https://github.com/quokka-lisp/quokka-lisp/issues/337)).
  The page moves the boundary while the gap is dragged and tells the world
  the sizes once, on release; the world keeps them as the split's weights,
  so a desktop switch and a reload keep them.
- **Commits, rolling back and save points** ([#328](https://github.com/quokka-lisp/quokka-lisp/issues/328)).
  A commit gives a message and a number to one system's definitions as
  they are, keeping the definition objects themselves; an empty commit is
  refused. Rolling back puts the definitions back as the commit has them,
  by loading their text, and removes those made since, keeping variables
  and their data. Both run as listener entries, so they are journalled and
  replayed. A save point keeps the whole world in the page's storage, and
  restoring one goes through a redo record in `meta.json`, so a tab that
  dies half way is finished when the world next opens. The browser and the
  start page mark what changed since the last commit, and *History* lists
  the changes, the commits and the save points.
- **Quokka's own definitions have a text** ([#341](https://github.com/quokka-lisp/quokka-lisp/issues/341)).
  Commands, viewers, layouts, inks, presentation types and presentation
  methods are recorded as definitions with their text. Until this a
  package's text, a commit and a rollback left them out without a word.
  A program's own macro that expands into a single definition has it
  recorded too, installing a package's text no longer runs a definition
  again because it was typed in another package, and rolling back a
  function that has become a command since brings the function back.
- **A system exported as files** ([#329](https://github.com/quokka-lisp/quokka-lisp/issues/329),
  its first half). *Export System hop* writes each package's text, a file
  that loads them in order, and the values of the variables marked
  `(save-with-value *levels*)`, as forms that make them again through
  `make-load-form`, with what they share still shared. The browser saves
  the files as one zip archive. A value that cannot be written stops the
  export with the path to it, and so does a private object;
  `object-for-export` says what an export writes in an object's place, and
  a private store is written empty.
- **An application exported as a web page** ([#329](https://github.com/quokka-lisp/quokka-lisp/issues/329),
  its second half). *Export As Web Page hanoi* makes one HTML file, 1.5 MB,
  that opens from a double click and runs the puzzle, with the machine and
  a world of its own inside. The world is a new one, made without the
  environment by `quokka build --application` and given the system's
  exported files, so nothing else of the author's is in it. An error nobody
  handles stops the program, and offers to restart it or to save a report.
  *Export As Open Web Page* puts the environment in as well. The page does
  not yet keep what its user does ([#344](https://github.com/quokka-lisp/quokka-lisp/issues/344)).
- **The debugger in a tile** ([#331](https://github.com/quokka-lisp/quokka-lisp/issues/331)).
  An error is told in the listener as before, its restarts can be clicked,
  and *Debug* opens a tile with the calls, the chosen one's variables, *Edit*
  and *Retry*. A function can be installed from the editor while the form
  waits. All of it goes in at the debugger's prompt, so a reload does it
  again. An undefined function or an unbound variable now has SBCL's
  restarts, and in front of them the nearest defined names, *Use ADD-RECORD
  instead*. A definition typed at the debugger keeps its text and comments,
  which it had lost.
- **A command that fills the heap says so** in the viewer, as one that
  signals an error does. The command loop used to end, and was started again
  with nothing shown.
- **Two leaks closed in the text export**: a package's name could put a
  file outside the archive's folder, and a private object inside a
  definition written from its form was not refused.
- **`subtypep` answers for a class with a metaclass of its own**
  ([#342](https://github.com/quokka-lisp/quokka-lisp/issues/342)). It never
  returned, and so any argument typed on the command line hung the world
  once the Rolodex, whose cards are such a class, was loaded.

## Phase 6: a Rolodex, with tables, fields and stores

Phase 6, *tables, fields and stores*
([#297](https://github.com/quokka-lisp/quokka-lisp/issues/297)), ends at the
gate the roadmap set it: the Rolodex tutorial in
[`docs/tutorials/rolodex.md`](docs/tutorials/rolodex.md) runs as written,
minus systems and export, and survives a reload. You type a card class, a
store and two viewers into the listener, open a layout beside it, and use
the Rolodex: a search bar that narrows a table of cards as you type, *Edit*
and *Delete* on every row, an editor whose fields refuse a phone number with
a letter in it and whose *Save* does not apply until they are right, and a
question before a card is deleted. Redefine the card class with a birthday,
and every card is the same object with a new slot. Reload the tab, and the
cards and the layout are there again.

That needed, in this order:
- stores that can be trusted across a reload, and every listener form
  journalled with the host's answers to it and replayed;
- events as objects, handled by methods on their class, and every part of
  the screen reached from the keyboard;
- tables whose columns the page sizes, fields bound to places and checked
  by their presentation types, and forms of them;
- commands that take an object after their viewer, and ask first;
- layouts of named slots, `store-undo`, and files kept in the world;
- `updating-output`, which draws again only the output whose inputs
  changed: a key at a list of a hundred rows went from 4.8 million steps
  to 0.58 million ([#299](https://github.com/quokka-lisp/quokka-lisp/issues/299)).

The gate is a test: `scripts/smoke-wasm.mjs` types the tutorial into the
listener and checks every screen it describes, and a test of the browser's
world reloads it ([#270](https://github.com/quokka-lisp/quokka-lisp/issues/270)).
The reload test found that a replayed form which opened a layout waited for
the command loop while the command loop waited for it; the main process now
runs what a replayed form posts. A test that pressed Stop at moments swept
across the first sixty thousand steps after an Enter found that a Stop
landing before the world had read the Enter left the form running; Stop now
throws away the input the world has not read, as a terminal does
([#298](https://github.com/quokka-lisp/quokka-lisp/issues/298)).

A person's `(defun length ...)` no longer ends the world. A defining form
that names a `COMMON-LISP` symbol, or one external in a `QUOKKA-` package,
is refused with a `package-error` and a `continue` restart that defines it
anyway, as SBCL's package lock refuses it
([#253](https://github.com/quokka-lisp/quokka-lisp/issues/253)). A
differential test now reports a condition of a type of its own as the
standard type it belongs to, as the SBCL oracle does.

A replayed form that does not end no longer needs Stop. The machine counts
each process's own steps against a *step allowance* and ends the process
when it is spent, as `terminate-thread` does. Replay gives each listener
form a hundred million steps; a form that runs out comes back marked, and
*Run Again* runs it. Because the count is the process's own, a form is given
up at the same point on every machine. A process has a slot more for it, so
the image format is 13
([#223](https://github.com/quokka-lisp/quokka-lisp/issues/223)).

Stop in the browser only asks. The page's next calls of `run` wind the
stopped form down in their ordinary slices, where the Stop button used to
run up to a million steps in one call and freeze the page. While it winds
down only the main process runs and only its requests are answered, so its
cleanups get the whole million steps however many threads are busy
([#249](https://github.com/quokka-lisp/quokka-lisp/issues/249)).

A background thread whose error opens the debugger now says one line,
naming itself and the error, before it waits for the console; it used to
wait in silence until the main process joined it. The line, and the line a
thread says when it ends, are each written in one call, so two threads no
longer interleave inside one. `join-thread` returns a second value saying
why it returned the default, `:abort` or `:timeout`, and
`join-thread-error` has `join-thread-problem` and SBCL's report for each
problem. A random state read with `#S` is checked before it is used
([#265](https://github.com/quokka-lisp/quokka-lisp/issues/265)).

A program that sheds what it holds on `storage-condition` is told again the
next time the heap fills. The reserve granted for the telling is taken back
as soon as what is alive fits under the limit with the whole reserve to
spare, where it used to wait until the world was below half the limit
([#250](https://github.com/quokka-lisp/quokka-lisp/issues/250)).

A special variable's cell index is given back when its symbol dies: the
collector renumbers the indices live symbols hold so they run from 0 with
no holes, moves every process's cells to match and cuts the bindings
vectors back, so binding gensyms by
`progv` no longer grows the world for good
([#247](https://github.com/quokka-lisp/quokka-lisp/issues/247)). A loaded
image's cell counter and every symbol's index are verified, and a binding
the heap has no room for is a full heap, not a panic or a killed process
([#244](https://github.com/quokka-lisp/quokka-lisp/issues/244)).

Two more kinds of damaged image are refused when they are loaded, where
each used to load and then panic the machine. One has a binding record on
its stack that names something other than a symbol
([#245](https://github.com/quokka-lisp/quokka-lisp/issues/245)). The other
has a main process whose function register is not compiled code, or whose
request register is not a request a host can read
([#246](https://github.com/quokka-lisp/quokka-lisp/issues/246)). The second
was reachable only by a host that carries a saved computation on with
`vm::one_slice`, as the browser's does.

A notification given to a wait queue is no longer lost when a waiter that
times out, or is ended, leaves at the same moment: a waiter leaving untold
marks its token instead of taking it out of the queue without the mutex,
and a waiter whose time ran out just after it was told answers t
([#252](https://github.com/quokka-lisp/quokka-lisp/issues/252)).

`progv` no longer binds a constant: `nil`, `t`, a keyword or a
`defconstant` name signals an error, as in SBCL, where it used to bind it
and leave `(symbol-value nil)` answering 1 inside. The unsupplied marker
of lambda lists is a symbol in the heap's static area that no package
holds, where `quokka::|UNSUPPLIED MARKER|` used to name it and make a
supplied argument look unsupplied. Image format 14
([#248](https://github.com/quokka-lisp/quokka-lisp/issues/248)).

A `defmethod` evaluated in one thread while another computes an effective
method of the same generic function is no longer lost: the other thread
used to put what it had computed, from the old methods, into the cache
the `defmethod` had just emptied, and later calls never saw the new
method. Each generic function now has a generation, a fresh cons for each
change of its methods, and an effective method is kept only if the
generation and the epoch are what they were before it was computed,
checked and stored under a small lock, `%dispatch-lock`. The caches kept
with the dispatch epoch (a class's constructor, the initargs it accepts,
whether it is plain, and the display's) read the epoch before computing,
where they read it after and stamped an old answer with the new epoch;
`defclass` moves the epoch again once the class is whole, where it moved
it only before setting the superclasses
([#254](https://github.com/quokka-lisp/quokka-lisp/issues/254)).

`proclaim` takes a declaration of any length again: the display's own
`%proper-list-p`, which gives up after a thousand conses, had replaced the
library's of the same name for every caller. It is
`%short-proper-list-p` now; the library's answers nil for a circular list,
which it walked for ever. `scripts/check-lisp-names.sh`, run by the
check and by CI, fails for a name defined in two Lisp files unless
`scripts/lisp-names-allowed.txt` says why
([#255](https://github.com/quokka-lisp/quokka-lisp/issues/255)).

`ash`, `logand`, `logior`, `logxor` and `mod` on two fixnums no longer take
the path written for bignums: a shift right is 119 steps where it was
1,428, a `logand` 90 where it was 210, a `mod` 42 where it was 195.
Reading the clock is 88 steps where it was 601, its digits read by a
loop rather than by `parse-integer`, which was some 500 of them. `(ash 1.5 2)` is a `type-error`,
as in SBCL, where it answered 6.0. The forms are in the step benchmark
([#256](https://github.com/quokka-lisp/quokka-lisp/issues/256)).

The terminal's REPL prints every value of a form, a line each, and
`; No values` for none, where it printed the first alone and `NIL` for
none; and it sets `*`, `/`, `+` and their kin, as the browser's listener
does, through the same function. `%host-step` answers `(:values "v1"
...)`, and a host's `Outcome::Values` carries every value
([#258](https://github.com/quokka-lisp/quokka-lisp/issues/258)).

A documentation string is kept where SBCL keeps it: a function's, a
macro's, a compiler macro's and a setf expander's go with the definition,
so a new one has its own string or none, and a function's name and its
object share one; a variable's, a class's, a type's, a structure's and a
generic function's stay until a definition gives another. A string set
with `(setf documentation)` hid every later definition's. A slot
definition's string can be read and set, and `macro-function` gives the
same function each time it is asked, and the one it was given
([#259](https://github.com/quokka-lisp/quokka-lisp/issues/259)).

`encode-universal-time` and `decode-universal-time` check their arguments
as SBCL declares them, a `type-error` for month 13, hour 24, a float, a
zone past 24 or a time before 1900; a two-digit year fifty years ahead is
fifty years back. `check-type` writes its message when the error happens,
so a library file compiled before the printer can use it
([#260](https://github.com/quokka-lisp/quokka-lisp/issues/260)).

`loop` signals a `type-error` for a step that is not a positive number,
`by 0` included, which ran for ever, and for a value of the wrong type in a
variable the program gave a type, `(loop for i of-type float from 1 ...)`,
when it is bound or stepped, as SBCL's compiler does with the declarations
SBCL's `loop` makes. `type-of` of 0 and 1 is `bit`, as in SBCL. An untyped
loop costs what it did
([#261](https://github.com/quokka-lisp/quokka-lisp/issues/261)).

A displaced array must ask for its target's element type, compared after
upgrading, and may not be given initial contents; `adjust-array` keeps an
array's element type. Each is a `simple-error` with SBCL's message, where
the array used to take the target's type silently
([#262](https://github.com/quokka-lisp/quokka-lisp/issues/262)).

A variable declared special where it is read draws no warning that it is
undefined, and an undefined setf function is named as written, `(SETF
FOO)`, not by the symbol that holds it
([#263](https://github.com/quokka-lisp/quokka-lisp/issues/263)).

`subtypep`'s memo of compound standard specifiers holds at most 1,024
answers and is emptied when full, where three thousand `(integer 0 i)`
questions left three thousand answers in it for good
([#264](https://github.com/quokka-lisp/quokka-lisp/issues/264)).
`smoke-browser.sh` no longer fails a page that passed: `grep -q` stopping
early broke the pipe from `printf`, which `pipefail` counted as a failure
([#307](https://github.com/quokka-lisp/quokka-lisp/issues/307)).

`defclass` refuses to change a class's metaclass, as SBCL does, and forgets
the slot functions' remembered plain layout when it redefines a class, so a
metaclass given a watching superclass is seen at once; `shared-initialize`
asks `slot-boundp-using-class` when a program's method is there; a standard
class under a class of a program's metaclass asks `validate-superclass`
([#266](https://github.com/quokka-lisp/quokka-lisp/issues/266)).

`upgraded-array-element-type` answers `(unsigned-byte N)`, `(signed-byte N)`
and `(mod N)` at once instead of asking `subtypep` five questions: with the
memo bounded, ansi-test's PRINT.VECTOR.2 had come to fifteen million steps
and timed out ([#308](https://github.com/quokka-lisp/quokka-lisp/issues/308)).

A definition's text knows block comments and the forms `#+` and `#-` skip,
and a system definition's text, or a journalled one, is read back with the
standard readtable and base
([#267](https://github.com/quokka-lisp/quokka-lisp/issues/267)).

A test holds rule 6's export list: `COMMON-LISP` exports its 978 symbols
and nothing else, against SBCL, and `COMMON-LISP-USER` uses only it; seven
comments that described an earlier system say what is there now
([#268](https://github.com/quokka-lisp/quokka-lisp/issues/268)).

What a stopped form printed last stays in its own entry, and output with no
form running goes above the prompt, never under it
([#233](https://github.com/quokka-lisp/quokka-lisp/issues/233)).

`close-viewer`, `redisplay`, `set-layout`, `use-theme`, `define-ink`,
`shade`, `focus-record` and `(setf record-property)` take themselves to the
command loop, and any other change to the page from another process
signals an error naming `post-to-command-loop`
([#234](https://github.com/quokka-lisp/quokka-lisp/issues/234)).

A posted thunk says whether the viewers are drawn again after it
(`:redisplay`). What a form prints, and its values, only flush the display;
the end of the form draws once. Printing 2,000 lines drew a viewer beside
the listener 97 times, and now not at all
([#235](https://github.com/quokka-lisp/quokka-lisp/issues/235)).

Typing in a long text costs a few steps a character where it cost 120 to
260: two primitives find and copy characters in a string, at most 4,096 a
call, and the event reader copies the runs between escapes. Tab finds the
token at the caret from a table of the ASCII characters and stops there
([#236](https://github.com/quokka-lisp/quokka-lisp/issues/236)).

`use-theme` checks a theme's colours, and the page takes a colour only as
`#rrggbb`, sets it with `setProperty`, and builds every class from a world
name through one function: a theme could write any rule into the page's
style sheet, also from a `#form` link
([#237](https://github.com/quokka-lisp/quokka-lisp/issues/237)).

`special-operator-p` is true of `%handler-case`, the compiler's own special
operator, as SBCL's is of its internal ones, so `fdefinition` of it no
longer signals and Tab beside it lists it. A list of more than 200 names
ranks the shortest and counts the rest: `(quokka::%` and Tab cost 28.5
million steps and now 3.5 million. An editor pairs each opening with its
conventional closing, `{` with `}`, never by character order
([#238](https://github.com/quokka-lisp/quokka-lisp/issues/238)).

The command line names the commands a name could mean, where it said there
was none; finds a command by its function's name, with or without its
package, and with any spacing; and a `:when` that signals gives what it
signalled as the reason, on the line, a button and a menu, where it was
dropped ([#239](https://github.com/quokka-lisp/quokka-lisp/issues/239)).

The page reads and applies what the world sent a batch at a time, and a
batch it cannot read, cut off or nested too deep, no longer throws away the
good ones before it; the page sends `(:resend)`, and the world sends the
whole surface again without restarting a viewer
([#240](https://github.com/quokka-lisp/quokka-lisp/issues/240)).

A frame with two or more bar commands is changed in place again, and a
button changed in place is given its new hover text: the command bar's
states are four items each since buttons say why they do not apply, and
the walks over them still stepped three
([#310](https://github.com/quokka-lisp/quokka-lisp/issues/310)).

A right press on what a program drew offers *Show the code that drew
this*, the definition of the function that drew it in the inspector, and a
program's method on a system generic function, such as a viewer's
`display-viewer`, now counts as the code that drew. The reader's package
errors are `reader-error`s and `package-error`s that name the symbol and the
package, in SBCL's words. A command's `:keys` that are not keys are refused
when it is defined, and `define-viewer` answers the viewer's name. One
function builds the prefix of a key held with modifiers, one builds a menu,
one makes a text record, and one asks whether a record is inside another
([#243](https://github.com/quokka-lisp/quokka-lisp/issues/243)).

A stored world is checkpointed at the latest thirty seconds after its
first unsaved change, where a tile that changed the world every frame put
the checkpoint off for ever; the snapshot is checked in a worker, off the
page's thread; and each journal entry is appended to its file, where every
entry rewrote the whole journal
([#221](https://github.com/quokka-lisp/quokka-lisp/issues/221)).

When a stored world's journal cannot be written (the browser's storage is
full, or another tab deleted the world), the bar says beside the world's
name since when its work is not kept and why, until the journals are
written whole again; it was said only in the console
([#222](https://github.com/quokka-lisp/quokka-lisp/issues/222)).

A world saved while a listener form reads a line, or waits in the
debugger, opens with the form still waiting at its line, and the line
typed there is what it reads; the form was ended as the environment
started again, which left its line without keys, a new prompt under it and
its thread waiting for ever
([#224](https://github.com/quokka-lisp/quokka-lisp/issues/224)).

A world whose program was stopped after failing three times saves an
image that loads: the computation given up left the main process on a
function with no instructions, which `load`'s verifier refused
([#225](https://github.com/quokka-lisp/quokka-lisp/issues/225)).

The page's storage is a module of its own, `worlds.js`, tested in Node
against a file system kept in memory: a tab that dies at any of a
session's operations loses no entry it had written, and a write that fails
at any of them is said and repaired. A real-browser run opens the
environment with storage, crashes its tab, and finds in a new one a form
kept by the snapshot and one by the journal. The test found that a world left half
made by a tab that died broke the start page for good; it is now left off
the list ([#226](https://github.com/quokka-lisp/quokka-lisp/issues/226)).

Two processes never take one journal number, which made replay skip the
second entry; the data journal gives back a stored list that begins with
`:stored` and a bit vector as they were, and refuses by name a circular
structure, an uninterned symbol and a vector it would give back changed; a
store prints as itself, where inside a transaction its printing never
ended; a definition journalled in a package the world no longer has is not
replayed, and replay says why; a transaction nested in one on another store
is its own, as the design now says
([#228](https://github.com/quokka-lisp/quokka-lisp/issues/228)). Weak
tables for the stores' tables are
[#312](https://github.com/quokka-lisp/quokka-lisp/issues/312).

Tab and Enter indent Lisp in every Lisp editor, as SLIME does with
`tab-always-indent` set to `complete`: Tab indents the caret's line, or
every line of a selection, and completes only on a line already indented
right; Enter starts the next line indented. A body goes two columns in,
where the body starts known from a table for the Common Lisp operators and
from `&body` in any other macro's lambda list
([#322](https://github.com/quokka-lisp/quokka-lisp/issues/322)).

## Phase 5: a tutorial that runs as written

Phase 5, *presentations and commands*
([#199](https://github.com/quokka-lisp/quokka-lisp/issues/199)), ends at the
gate the roadmap set it: the Tower of Hanoi tutorial in
[`docs/tutorials/tower-of-hanoi.md`](docs/tutorials/tower-of-hanoi.md) runs
as written. You type the program into the listener in the browser, form by
form, and `open-viewer` opens the puzzle in a tile beside the listener, with
Back and Forward buttons on its frame. The arrow keys step through the
solution, and *Step Forward* typed at the command line says why it no longer
applies once the puzzle is solved. Redefine `draw-disk` and the tile is
drawn again with the new disks, at the same move.

Each value the listener prints is now a **presentation**, an object on the
screen that knows what it stands for: right-click it to inspect it, or drag
it into the form you are writing. Reload the tab and the world comes back as
you left it, the listener included, from its last snapshot and three
journals kept in the browser's private file system.

That needed, in this order:
- a step benchmark that fails the check when a common form becomes dearer;
- one change of the image format: processes that park while they wait, a
  value cell per process for special variables, and packed arrays of bytes
  and of doubles;
- `loop` (a port of MIT LOOP), `random`, a clock, `documentation` and `~T`;
- output records that belong to the command loop, and each listener form in
  a thread of its own;
- presentations, commands, `define-viewer`, `open-viewer` and the inspector,
  with every viewer in a tile whose frame Lisp draws, and themes as Lisp
  objects;
- the slot protocol of the metaobject protocol, journalled stores, and a
  world that keeps itself across reloads;
- help while you type: history, completion, matching delimiters, and names
  that open their definitions.

The gate is a test: `scripts/smoke-wasm.mjs` types the tutorial into the
listener in Node and checks every screen the tutorial describes
([#210](https://github.com/quokka-lisp/quokka-lisp/issues/210)). What the
tutorial does with systems, the system browser, history and export belongs to
the environment, phase 7 since #323, and the tutorial says so. Phase 6, *tables, fields and stores*, with
the Rolodex tutorial as its gate, is next.

## The review after phase 4

We then reviewed everything built in phases 3 and 4
([#144](https://github.com/quokka-lisp/quokka-lisp/issues/144)) and found 54
things to fix (#145 to #198). Most were small, and are fixed. The largest was
cost: the system had been measured for being right and never for being fast.
A generic function call had come to cost 1,446 steps of the machine, against
4 for a plain call. After the review's fixes it costs about 120, an accessor
268, and `make-instance` 1,468 where it was 11,193; a hundred lines printed at
the listener take 0.48 s in the browser where they took 3.75 s. A **step
benchmark** now holds those gains: it counts what 36 common forms cost and
fails the check if one becomes dearer
([#169](https://github.com/quokka-lisp/quokka-lisp/issues/169)). Steps are
the same on every computer, so it needs no quiet machine.

The review also compared the system with the three tutorials in
[`docs/tutorials/`](docs/tutorials/), which had been written as the target
and which nothing ran. So the roadmap now has nine phases, and each
remaining phase's gate is a tutorial that runs as written: the Tower of
Hanoi for phase 5, the Rolodex for phase 6, Quokka Hop for phase 7 and daily
work inside the system for phase 8, the last two swapped since, with the
environment's gate made the two tutorials run in full
([#156](https://github.com/quokka-lisp/quokka-lisp/issues/156), [#323](https://github.com/quokka-lisp/quokka-lisp/issues/323);
[`docs/design.md`](docs/design.md), *Phases 5 to 8*).

## Phase 4: a world in a browser tab with a screen of its own

Phase 4, *the renderer and live text*
([#134](https://github.com/quokka-lisp/quokka-lisp/issues/134)), put a world
in a browser tab with a screen of its own. Open the page and you are at a
listener: type a form, press Enter, and its value appears under it. Any
earlier form can be edited where it stands and run again with Cmd-Enter; it
runs as a new entry, and the old results are struck through. An error opens
the debugger in the listener, with the same restarts and commands as at a
terminal, and Stop abandons a form that will not end.

Every part of that screen is drawn by Lisp. The world keeps **output
records** (a piece of text, an editor, a block of them, a picture), each with
an identity, and sends the page messages through a display protocol saying
what was added, changed or removed; the page's renderer only follows them.
A **viewer** can redraw itself after every event, and reconciliation keeps a record's
identity when it is drawn again in the same place, so the page changes only
what changed. The listener is one viewer, written in
[`lisp/library/listener.lisp`](lisp/library/listener.lisp). Pictures are
records too:

```lisp
(use-package :quokka-ui)
(with-drawing (t :width 120 :height 60)
  (draw-rectangle* 0 0 120 60 :ink +dim+)
  (draw-circle* 60 30 20 :ink +accent+))
```

draws a circle in the accent ink on a dim rectangle, under the form, as SVG.
In a terminal, which cannot show a picture, it says so. The design and its
thirteen decisions are [`docs/display.md`](docs/display.md). The gate,
*edit and evaluate a form in the browser*, was met on 27 Nov 2026 and is
tested three ways: the world's half from Rust, the whole screen through the
renderer's model in Node (it dumps the screen as text and compares it), and
both pages in a headless Chrome
([#142](https://github.com/quokka-lisp/quokka-lisp/issues/142)).

## Phase 3: fix a function from inside its error and retry the frame

Phase 3, *conditions and processes*
([#123](https://github.com/quokka-lisp/quokka-lisp/issues/123)), ends with the
gate it set itself. An error no longer throws away the computation that met
it: the world stops, shows the stack, and waits while you redefine the
function that failed, and then runs the failed call again.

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

That needed, in this order:
- CLOS with a small metaobject protocol;
- conditions and restarts, and the machine's own errors signalled through
  them;
- definitions that keep their source;
- frames that keep their calls;
- a console a world can read, and the debugger;
- processes (green threads, with SBCL's thread interface) and Go-style
  channels.

The gate is tested through the real `quokka` program, in the main thread and
in a thread (#133). The fixpoint still holds, and ansi-test now runs eighteen
groups, 12,568 of 17,739 tests passing, with every other one explained.

## Phase 2: the system reads, prints, evaluates and rebuilds itself in Lisp

Phase 1 ended with a compiled world built by itself (below). Phase 2, *self-hosting*
([#39](https://github.com/quokka-lisp/quokka-lisp/issues/39)), has since moved the
reader, the printer and the read-eval-print loop into Lisp, and taught a running
world to rebuild itself from its own source:

```
$ cargo run --release -p quokka -- build c1.qi
$ cargo run --release -p quokka -- rebuild c1.qi c2.qi
rebuilt: (:FORMS 2468 :REPLACED 1786)
c2.qi: 2435744 bytes, 304418 words, sequence 2
$ cargo run --release -p quokka -- c2.qi
quokka> (defpackage :geo (:use :cl) (:export :area))
#<PACKAGE "GEO">
quokka> (in-package :geo)
#<PACKAGE "GEO">
quokka> (defun area (r) (* r r))
AREA
quokka> (in-package :cl-user)
#<PACKAGE "COMMON-LISP-USER">
quokka> (list (geo:area 3) 'geo::area (eval (read-from-string "(+ 1 2)")))
(9 GEO:AREA 3)
```

**The phase's gate passes:** the compiled compiler reproduces itself. Every
compiled function is the same in the first build and in two rebuilds, and the
two rebuilt worlds are the same word for word, apart from gensym names. That
stays a standing test ([#50](https://github.com/quokka-lisp/quokka-lisp/issues/50)).
**And tier 1 is complete and measured**
([#82](https://github.com/quokka-lisp/quokka-lisp/issues/82)): of the 15,472
tests in ansi-test's fifteen tier-1 groups, 8,970 pass, and every one of the
rest was explained by a feature deferred to a later tier, such as `loop`, CLOS
or `typep` (the last two arrived in phase 3).
**How to build, run, rebuild and test it all is in the
[developer manual](docs/manual.md).**

## Phase 1: a compiled world, built by itself

At the end of phase 1 the plain REPL was the bootstrap interpreter; today
that is `quokka bootstrap`, and the same session runs unchanged in a world.

```
$ cargo run -p quokka -- bootstrap
boot> (defun fact (n) (if (= n 0) 1 (* n (fact (- n 1)))))
FACT
boot> (fact 20)
2432902008176640000
boot> (defun down (n) (if (= n 0) 'done (down (- n 1))))
DOWN
boot> (down 100000)
DONE
boot> (defstruct point x y)
POINT
boot> (let ((p (make-point :x 1 :y 2))) (setf (point-x p) 42) (point-x p))
42
boot> (handler-case (car 5) (type-error () 'that-was-not-a-list))
THAT-WAS-NOT-A-LIST
boot> (multiple-value-bind (value present) (gethash 'absent (make-hash-table))
          (list value present))
(NIL NIL)
boot> (macrolet ((twice (x) (list '+ x x))) (twice 21))
42
```

The phase 0 gate was *"`(fact 20)` runs; the GC survives an allocation stress
test."* Both passed. **Tier 0**, the harder target, is finished too: *enough
Lisp that the compiler, which is written in Lisp, can be interpreted*. And
phase 1's gate is met:

> *An image saves, reloads and resumes where it left off.*

```
$ cargo run -p quokka -- build world.qi
world.qi: 107144 bytes, 13347 words, sequence 1

$ cargo run -p quokka -- world.qi
world.qi: 13347 words, sequence 1 · compiled · tier 1
quokka> (reverse '(1 2 3))
(3 2 1)
```

That second start did not read `prelude.lisp`. It read a file of numbers into
a vector and began, which is what the design means by *booting means loading
an image, not running a build*. And the world in that file is **compiled**: the
prelude, every macro and the compiler are bytecode, every form typed is
compiled by the image's own compiler, and the interpreter never runs.

"Resumes where it left off" is the strong part, and it means what it says: a
sixty-deep recursion stopped after forty steps, saved, loaded into a
**different** heap and resumed there finishes and gives the right answer.
Nothing restarts it. That works because rule 4 put execution state in the heap
rather than on Rust's call stack, so there is no part of a computation a file
cannot reach.
