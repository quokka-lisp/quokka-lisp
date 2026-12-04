# Where the ideas came from

Nearly nothing in Quokka is new. The interesting work was choosing, and the
choosing is only checkable if the alternatives are named. So this page is the
book cut a different way, by decision, with the source that informed it and,
where it matters more, what was deliberately *not* taken from it.

[Further reading](further-reading.md) is the other page: what to read, and
why. This one is what was borrowed.

Two reasons it exists.

A decision with a source attached can be argued with, because the source can
be read and the reasoning checked. A decision with no source is
indistinguishable from a guess that happened to work, and this book's whole
claim is that the reasoning is the content.

The second reason is smaller and more practical. A name can be searched for
and a description cannot: "the trick where the closure has to work for every
lifetime" is a sentence you cannot look up, while *rank-2 branding, as in
Haskell's `ST` monad* is three words that lead somewhere.

---

## The substrate

| decision | where it came from | what was left |
| --- | --- | --- |
| One tagged word per value, type in the low bits | The Lisp machines, the Ivory processor's tagged memory in particular ([1](part-1-substrate/01-one-word-for-everything.md)) | Their hardware did the tag checks; ours are instructions, which is why the fixnum tag is a single zero bit |
| A copying collector, scan trailing free | Cheney, "A Nonrecursive List Compacting Algorithm" (*CACM* 13:11, 1970); Jones, Hosking & Moss, *The Garbage Collection Handbook* (2nd ed., 2023) ([6](part-1-substrate/06-cheneys-algorithm.md)) | Generational collection, until the environment allocates enough to want it |
| Holding a value across a collection is a **compile** error | Launchbury & Peyton Jones, "Lazy Functional State Threads" (*PLDI* 1994): the `ST` monad's rank-2 trick, where a computation must work for *every* state thread and so can leak nothing out of one. In Rust the same idea is called **generativity**, or branded types; Yanovski et al., "GhostCell" (*ICFP* 2021), is the careful treatment ([4](part-1-substrate/04-rooting.md)) | A shadow stack of roots, which every real collector uses and which costs a runtime check instead of a type |
| Saving the whole world to a file | Smalltalk-80, Interlisp and Genera all did it; Goldberg & Robson, *Smalltalk-80: The Language and Its Implementation* (1983) ([7](part-1-substrate/07-saving-a-world.md)) | Smalltalk's *changes file* beside the image, as such. Its job, losing nothing since the last save, is done since phase 5 by journals kept between snapshots: one of every form the listener runs and one of every store transaction ([117](part-13-presentations/117-a-world-that-keeps-itself.md), [#24](https://github.com/quokka-lisp/quokka-lisp/issues/24)) |
| Asking the host by leaving a request in the heap, not by calling it | The blocking system call (Tanenbaum & Bos, *Modern Operating Systems*, 2014); completion queues (Axboe, *Efficient IO with io_uring*, 2019); the Proactor pattern (Schmidt et al., *POSA 2*, 2000) ([31](part-5-the-image/31-asking-the-outside-world.md)) | Rust `async` and callbacks, both rejected because neither can be saved in an image |
| Building the compiled world by compiling everything with the interpreted compiler, then running the results | Hart and Levin's Lisp compiler at MIT, *The New Compiler*, AI Memo 39 (1962), the first compiler written in the language it compiles, brought up through the interpreter ([32](part-5-the-image/32-a-world-made-of-bytecode.md)) | A one-pass build, which cannot work while the compiler is interpreted Lisp calling the functions being replaced |
| Checking an implementation by running the same tests on others and requiring agreement, including two evaluators of one language against each other | Differential testing: McKeeman, *Differential Testing for Software* (1998); aimed at compilers by Yang et al., *Finding and Understanding Bugs in C Compilers* (2011) ([12](part-2-reading-and-running/12-agreeing-with-something-else.md), [33](part-5-the-image/33-two-evaluators-one-answer.md)) | Writing the expected answers by hand, which proves an implementation does what its author believed |
| Torture mode | The classical version collects on **every allocation** | Ours collects at every *mutation boundary*, because the rooting discipline above makes the bug the classical one hunts unrepresentable here. The same idea, adapted to a system where half of what it looks for cannot happen |

## Reading and running

| decision | where it came from | what was left |
| --- | --- | --- |
| An evaluator with explicit registers and heap frames | SICP §5.4's explicit-control evaluator ([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md), [9](part-2-reading-and-running/09-what-a-form-means.md)) | A recursive `eval`, which is shorter and cannot stop. The browser decided this, not taste |
| Two namespaces (a Lisp-2) | Common Lisp itself; Gabriel & Pitman, "Technical Issues of Separation in Function Cells and Value Cells" (1988) ([10](part-2-reading-and-running/10-functions-and-scope.md)) | Scheme's single namespace, which would have made `(flet ((list …)) …)` impossible to mean |
| Unhygienic macros with `gensym` | Graham, *On Lisp* (1993), chapters 7–10 ([15](part-2-reading-and-running/15-code-that-writes-code.md), [17](part-2-reading-and-running/17-why-macros-matter.md)) | Hygiene: Kohlbecker et al., "Hygienic Macro Expansion" (*LFP* 1986), and Flatt's "Binding as Sets of Scopes" (*POPL* 2016). Rejected for a reason, and chapter 17 is the argument |
| Conditions that are objects, signalled before unwinding | Pitman, "Exceptional Situations in Lisp" (1990); *CLtL2* chapter 29 ([20](part-2-reading-and-running/20-errors-you-can-catch.md)) | Restarts and `handler-bind`, the half that makes it a *condition* system rather than exceptions, were left for phase 3, which built both ([80](part-8-conditions/80-handlers-that-do-not-unwind.md), [82](part-8-conditions/82-restarts.md)) |
| `%` for the implementation's own names | SBCL's `sb-impl::` and `sb-int::` ([22](part-2-reading-and-running/22-the-percent-names.md)) | The package system behind it, which is what makes theirs a mechanism and ours a convention |
| A second value register, `UNBOUND` for "just one" | *CLtL2* §7.10 argues against returning a list instead ([23](part-2-reading-and-running/23-more-than-one-answer.md)) | — |

## Compiling

| decision | where it came from | what was left |
| --- | --- | --- |
| Compiling as *moving work to a time that happens once* | SICP §4.1.7, which separates `analyze` from execution without introducing bytecode at all ([24](part-3-compiling/24-why-compile-at-all.md)) | — |
| A **stack** machine | Goldberg & Robson's Blue Book, part four; Queinnec, *Lisp in Small Pieces*, chapter 7 ([25](part-3-compiling/25-a-machine-made-of-instructions.md)) | A register machine, and this is the clearest case of going *against* a source. Ierusalimschy, de Figueiredo & Celes, "The Implementation of Lua 5.0" (2005), is Lua moving from a stack machine to a register machine and getting substantially faster. We read it and stayed, because the cost is a register allocator, a lot to add to a machine meant to be small enough for one person to read (rule 7). When we chose, rule 7 also held the Rust to fifteen thousand lines, a count we later dropped ([4](part-1-substrate/04-rooting.md)) |
| Packed bytes, **operand widths fixed per opcode** | The JVM and CPython both pack ([24](part-3-compiling/24-why-compile-at-all.md), `docs/bytecode.md`) | CPython's variable-width operands and `EXTENDED_ARG`. Variable widths make an instruction's size depend on its operands, which makes jump distances depend on sizes, which makes an assembler iterate to a fixpoint (*branch relaxation*). Fixing the widths avoids it entirely. Lua's fixed 32-bit instruction word was the other option and lost on size |
| `max-stack` in a compiled function | The JVM class file's `max_stack`, checked once at call time instead of bounds-checking every push | — |
| Ceilings are compiler errors: 64 KB of code per function | The JVM's identical per-method limit, for the identical reason | — |
| A **verifier**: one pass at load, checking stack discipline | Lindholm & Yellin, *The Java Virtual Machine Specification*, §4.10 ([27](part-3-compiling/27-leaving-early-again.md)) | Built, after two bugs argued for it. It checks stack discipline and jump targets, not types |
| Lexical addressing, `(depth, index)` instead of a name | Queinnec, *Lisp in Small Pieces*, chapter 5 ([26](part-3-compiling/26-where-is-the-variable.md)) | — |
| Keeping the environment chain | — | Flat closures and stack-allocated locals: Dybvig, *Three Implementation Models for Scheme* (1987). Deferred rather than rejected, with the cost written down: the instruction set changes when they arrive |
| Not adding `LREF0`, `CONST8`, `CALL1` | The JVM's `iload_0` and CPython's `LOAD_FAST` are exactly these | Deliberately not taken. Each is a second spelling of an instruction that already exists, and rule 7 says the readable version goes first |
| Speed later from dispatch and caching, not a JIT | Ertl & Gregg, "The Structure and Performance of Efficient Interpreters" (2003); Deutsch & Schiffman, "Efficient Implementation of the Smalltalk-80 System" (*POPL* 1984), for inline caches | A JIT, which is a second compiler per processor |
| One evaluator at a time: the interpreter bootstraps, then goes cold | SBCL, where `sb-ext:*evaluator-mode*` is `:compile` and the full interpreter is off by default ([24](part-3-compiling/24-why-compile-at-all.md)) | A mixed image, which would have bought an earlier running system at the price of a boundary every unwinding path had to understand |
| Literals are read-only | CLHS 3.7.1 leaves modifying one undefined; SBCL puts constants in a read-only space and signals ([#26](https://github.com/quokka-lisp/quokka-lisp/issues/26)) | Treating "undefined" as permission to share without protecting, which is legal and makes the resulting bug undebuggable |
| Inlining `+` but not a user's function | CLHS 11.1.2.1.2, the package-lock rule, which makes redefining a `COMMON-LISP` symbol undefined, read as a licence ([25](part-3-compiling/25-a-machine-made-of-instructions.md)) | — |
| Sharing identical literals in an image | **Interning**, or *hash consing* in general: Ershov (1958); Goto, "Monocopy and associative algorithms in extended Lisp" (1974) | Not built. A general run-time intern table needs weak references and collides with rule 9 |

## Self-hosting

| decision | where it came from | what was left |
| --- | --- | --- |
| Special variables by **shallow binding**, the value in the symbol | Baker, "Shallow Binding in Lisp 1.5" (*CACM* 21:7, 1978); Genera's processes worked this way ([35](part-6-self-hosting/35-variables-that-follow-the-call.md)) | Deep binding, where a read searches the thread's list. With threads (phase 3) shallow binding made a switch swap every binding open, and phase 5 replaced it with a value cell for each process, below |
| Packages as Lisp objects in the library, adopted from the Rust symbol table after the build | Rule 1 read strictly, and SBCL, whose package system is also Lisp ([36](part-6-self-hosting/36-whose-symbol-is-it.md)) | A package-aware reader and `intern` in Rust, which would have put a structure ordinary programs create and change below the primitive table |
| Eight Latin-1 characters to a word, for constants only | ISO 8859-1 being exactly Unicode's first 256; SBCL's `base-string` split ([37](part-6-self-hosting/37-eight-characters-to-a-word.md)) | UTF-8, whose variable width turns indexing into a scan and a write into a resize. Also SBCL's split applied to writable strings, which we avoided by packing only what can never be written |
| A **readtable** the program can change, rather than a `match` on the next character | CLHS 2.1.4 and 2.2 ([38](part-6-self-hosting/38-reading-in-lisp.md)) | A fixed `cond` with readtables later, which would have meant rewriting the dispatch and every macro character |
| Which names the printer puts bars around, measured in SBCL rather than read from the standard | CLHS 22.1.3.3 permits more than it requires, and rule 6 makes SBCL the oracle ([39](part-6-self-hosting/39-printing-in-lisp.md)) | Guessing from the reader's rules, which disagrees with SBCL on `A#` and on potential numbers |
| A rebuild in two passes, so that a compiler is never replaced while it runs | GCC's three-stage bootstrap and `make compare` ([41](part-6-self-hosting/41-the-image-rebuilds-itself.md)) | A plain sequence of `load`s, where the second half of `compile.lisp` is compiled by a compiler that is half new |
| Comparing C1 with C2 as well as C2 with C3 | Wheeler, "Countering Trusting Trust through Diverse Double-Compiling" (2005) ([42](part-6-self-hosting/42-the-fixpoint.md)) | Comparing only C2 with C3, which shows a fixed point but says nothing about whether the interpreter and the VM agree |
| Measuring tier 1 against the ANSI test suite, with a ratchet | The suite itself, which is MIT-licensed as this project is ([49](part-6-self-hosting/49-ansi-test.md)) | Counting our own tests, which measures what we thought to write down |

## Objects

| decision | where it came from | what was left |
| --- | --- | --- |
| `subtypep` by splitting every type into disjoint kinds and comparing kind by kind | Baker, "A Decision Procedure for Common Lisp's SUBTYPEP Predicate" (1992); SBCL's type system is built the same way ([72](part-7-objects/72-what-is-a-type.md)) | — |
| Classes as ordinary objects, CLOS written in Lisp | Kiczales, des Rivières & Bobrow, *The Art of the Metaobject Protocol* (1991), Part I, whose Closette is a complete CLOS in about a thousand lines ([73](part-7-objects/73-classes.md)) | — |
| An instance as a wrapper and a separate vector of slot values | PCL, the CLOS that SBCL's descends from ([73](part-7-objects/73-classes.md)) | Slots inline after the wrapper, one step cheaper on every access, at the price of instances that cannot gain a slot and stay `eq` when their class is redefined |
| A generic function keeps a cache of effective methods by the classes of its arguments | AMOP §1.8 and PCL's caches ([74](part-7-objects/74-generic-functions.md)) | Ours took the idea in its plainest form, a list of entries searched in order, and chapters 101 and 114 put faster paths in front of it |
| An inline cache in front of dispatch | Deutsch & Schiffman, "Efficient Implementation of the Smalltalk-80 System" (*POPL* 1984) ([101](part-13-presentations/101-measured-for-being-right.md)) | A cache at each call site, as Smalltalk's; ours is in the generic function |
| A reader that is the only applicable method reads its slot by place | PCL's optimised accessors ([74](part-7-objects/74-generic-functions.md)) | — |
| Classes and generic functions a program can look inside | AMOP's introspective protocol, whose names every CLOS since has adopted ([78](part-7-objects/78-looking-inside-objects.md)) | Most of the intercessory half: no `compute-discriminating-function`, no `compute-slots`, and the readers stay ordinary functions. Phase 5 built the slot protocol a store needs ([115](part-13-presentations/115-slots-a-metaclass-can-see.md)) |

## Conditions, definitions and the debugger

| decision | where it came from | what was left |
| --- | --- | --- |
| `handler-bind` as the binding of a special variable to its cluster of handlers | SBCL's `*handler-clusters*` ([80](part-8-conditions/80-handlers-that-do-not-unwind.md)) | — |
| Definitions out of date after a macro changes are recompiled when a person asks | Genera's *Compile Changed Definitions*; Smalltalk's `compileAll` ([85](part-9-definitions/85-who-uses-what.md)) | Recompiling at once after each change, which recompiles everything against a set of macros that is half changed |
| Retrying a frame calls the current definition of its function's name | The rule SLIME uses when it retries a frame in SBCL ([87](part-10-frames/87-retrying-a-frame.md)) | Calling the frame's own function again, which for a redefined function is the broken one |
| Returning values of the debugger's choosing from a frame | SBCL's debugger command `return` ([87](part-10-frames/87-retrying-a-frame.md)) | — |

## Processes

| decision | where it came from | what was left |
| --- | --- | --- |
| Green threads: the system switches between processes itself, on one processor | Genera's processes; Smalltalk-80's `Process` and `ProcessorScheduler` ([90](part-11-processes/90-taking-turns.md)) | Oberon's single loop with no processes, which is simpler and freezes everything during a long command |
| A process loses the machine when its slice's step budget is spent | Erlang's scheduler, which counts reductions ([90](part-11-processes/90-taking-turns.md)) | — |
| Threads and locks under SBCL's names | SBCL's `sb-thread`, which bordeaux-threads also calls ([91](part-11-processes/91-threads.md)) | Genera's name, processes, which the design still uses |
| Channels, and `select` among them | Go, its runtime's channel algorithm, and Pike's distinction between concurrency and parallelism; ChanL is the nearest Common Lisp library ([92](part-11-processes/92-channels.md)) | Parallelism: the pool of worker worlds is designed and not built (#132) |
| A wake-up that comes before the wait is kept until the next park | Java's `LockSupport.park` and its permit ([104](part-13-presentations/104-waiting-that-parks.md)) | Condition variables alone, whose classic fault is the lost wake-up |
| A value cell for each process that binds a special variable | SBCL's thread-local storage ([105](part-13-presentations/105-a-value-cell-for-each-process.md)) | Deep binding, where a switch is free and every read a search (Baker, above) |

## The display

| decision | where it came from | what was left |
| --- | --- | --- |
| Output records kept in Lisp, and a backend that draws them | CLIM, the Common Lisp Interface Manager ([94](part-12-display/94-a-screen-the-world-does-not-own.md), [96](part-12-display/96-output-records.md)) | CLIM's measuring in Lisp: the world never sees a font, so the page lays out tables ([123](part-14-tables/123-tables.md)) |
| Messages between world and page are S-expressions | SLIME, which has talked to Lisp in S-expressions over a socket since 2003 ([94](part-12-display/94-a-screen-the-world-does-not-own.md)) | JSON, faster for the browser to read and a second notation for everyone else |
| Streams a program defines, as classes with generic functions | Gray's 1989 proposal to the standards committee, never adopted and provided everywhere, as SBCL's `SB-GRAY` ([95](part-12-display/95-streams-a-program-defines.md)) | — |
| Redrawing everything and sending only the differences | React's "virtual DOM" (2013), here over output records ([96](part-12-display/96-output-records.md)) | — |
| Moving as few records as must when siblings change order | The longest increasing subsequence, as Vue 3 uses it; patience sorting, Knuth, *The Art of Computer Programming*, vol. 3, 5.1.4 ([121](part-13-presentations/121-the-tutorial-as-a-test.md)) | — |
| Presentations: printed output that keeps the object it shows | The Symbolics Lisp machines, and CLIM after them ([112](part-13-presentations/112-objects-on-the-screen.md)) | — |
| A one-line command line under the tiles | Genera's command processor, made small ([112](part-13-presentations/112-objects-on-the-screen.md)) | — |
| Completion by the pieces of a hyphenated name, and a key that opens a name's definition | Zmacs, and SLIME's `slime-complete-symbol*` and `M-.` ([119](part-13-presentations/119-help-while-you-type.md)) | Meta as the key: in a browser on a Mac it is Cmd, and Chrome never lets a page have Cmd-N, so we used Alt |
| Events handled by methods on the viewer and the event | CLIM's `handle-event` ([122](part-14-tables/122-events-are-objects.md)) | — |
| `formatting-table`, `formatting-row`, `formatting-cell` | CLIM II, chapter 17 ([123](part-14-tables/123-tables.md)) | — |
| Fields that write a draft, laid out by `accepting-values` | CLIM's `accepting-values` ([124](part-14-tables/124-fields.md)) | CLIM's `accept`, which waits for the person; nothing in Quokka may wait |
| `updating-output` with a cache value | CLIM's incremental redisplay ([130](part-14-tables/130-drawing-only-what-changed.md)) | — |

## The library and stores

| decision | where it came from | what was left |
| --- | --- | --- |
| `loop` ported, not written | MIT LOOP, revised at Symbolics, from SBCL 2.6.10's `src/code/loop.lisp` ([107](part-13-presentations/107-loop.md)) | A small `loop` of our own, a day's work and easy to read, whose every missing corner a newcomer would have met as an error |
| `random` by xoshiro128** | Blackman & Vigna (2018) ([108](part-13-presentations/108-a-beginners-first-pages.md)) | SBCL's Mersenne Twister; the standard leaves the generator open |
| Days to a date in cycles of 400 years | Hinnant's `civil_from_days` ([108](part-13-presentations/108-a-beginners-first-pages.md)) | — |
| Stores that journal the commands made on their objects | Prevayler (2002), which named the pattern for Java, and bknr.datastore, its Common Lisp form, which ours follows ([116](part-13-presentations/116-a-store-that-remembers.md)) | — |
| One cache in the machine for the instruction fetch | Deutsch & Schiffman's inline cache again ([120](part-13-presentations/120-the-second-look.md)) | — |

## The shape of the project

| decision | where it came from |
| --- | --- |
| A whole system small enough for one person to read | **Project Oberon**, in which Wirth got an operating system, a compiler, an editor and a CPU into a book you can read and then build on an FPGA. It was a rebuke to the 15,000-line budget our first design sketch set for the Rust machine alone, a count we later dropped ([4](part-1-substrate/04-rooting.md)) |
| Tiled windows, not overlapping ones | Oberon's `Viewers.Mod` and `MenuViewers.Mod`, which did it in 1988 and then waited two decades for Linux to catch up ([#21](https://github.com/quokka-lisp/quokka-lisp/issues/21)) |
| Everything changeable from inside, live | Smalltalk |
| Presentations, commands, a system you work *inside* | The Lisp machines, Genera in particular |
| A book written alongside the system rather than after it | Tanenbaum's operating systems books, which explain a real system by building one |

---

## Where we went against a source, on purpose

These five are worth knowing. A book that only cites the sources it agreed
with is a reading list, and the disagreements are where the reasoning shows.

1. **Lua moved from a stack machine to a register machine and got faster. We
   stayed with a stack.** Their gain costs a register allocator, a lot to add
   to a machine meant to be small enough for one person to read, and the
   comparison is against a tree-walker a hundred times slower than either.
   When we chose, the Rust also had a budget of fifteen thousand lines, which
   we later dropped (chapter 4 tells why).
2. **CPython and the JVM use variable-width operands. We fixed them per
   opcode.** Smaller code, at the price of an assembler that iterates to a
   fixpoint. We wanted the one-pass assembler more than the bytes.
3. **Scheme solved variable capture with hygiene. We took `gensym`.** Chapter
   17 argues it; the short version is that the useful cases hygiene makes
   awkward are cases Common Lisp programmers actually write.
4. **The classical GC torture mode collects on every allocation. Ours collects
   at every mutation boundary.** Not a weakening: the rooting discipline makes
   the bug the classical version hunts unrepresentable, so what is left to
   hunt is the collector's own mistakes.
5. **The JVM verifies bytecode before running it.** So do we, now. This entry
   read "we do not, yet, and it is a gap rather than a decision" until two bugs
   of exactly the shape a verifier catches made the case. It is left in the
   list because what the verifier does *not* check is the part worth
   remembering: it proves a function cannot corrupt the machine, and says
   nothing about whether it is correct.

## A note on references in the chapters

Chapters 15 to 59 each end with a **References** paragraph. The others do
not. Chapters 1 to 14 cite inline where it matters, with SICP in chapter 2,
Cheney in chapters 3 and 6 and Ivory in chapter 1, because the convention of
a closing paragraph started later. From chapter 60 on, the chapters name
their sources in the text, at the decision each one informed, and stopped
repeating them in a paragraph at the end.

This page collects them all, by decision. For Part I it also names the
sources those chapters left out.
