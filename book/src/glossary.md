# Glossary

Every term this book uses that is not ordinary English, in a sentence or two,
with the chapter that explains it properly.

---

<a id="aba-problem"></a>
**ABA problem.** A check that a shared value is unchanged, fooled because it changed and then changed back: a value that went from A to B and back to A looks as if it never moved. Quokka met it in a generic function's cache, which is `nil` when empty and may be emptied while a thread computes something to put in it; each generic function now carries a *generation*, a fresh cons for each change of its methods, which can never come back. ([74](part-7-objects/74-generic-functions.md))

<a id="accessor-effective-method"></a>
**Accessor effective method.** The [effective method](#effective-method) an accessor gets when its standard method is the only one that applies: it checks that the instance's [wrapper](#wrapper) is its class's current one and reads the slot by its position. PCL calls it an optimised accessor. ([114](part-13-presentations/114-where-the-time-went.md))

<a id="addressing-mode"></a>
**Addressing mode.** How an instruction says *where* its operand is, rather
than what it is. Quokka's are: on the stack, written into the instruction, an
index into the function's constants, a `(depth, index)` pair into the scope
chain, or a symbol whose cell is read at run time. The term is from processor
design and carries over exactly. ([26](part-3-compiling/26-where-is-the-variable.md))

<a id="adjustable-array"></a>
**Adjustable array.** An array that `adjust-array` can resize while it stays the same object, so every reference to it sees the new size. In Quokka its header gets new data. ([55](part-6-self-hosting/55-arrays.md))

<a id="after-image"></a>
**After-image.** What a changed thing looks like after the change, written down in place of the change itself. A log of after-images can be applied by a program that does not know how the change was made. Quokka's exported pages keep one for each object in a store. ([144](part-15-environment/144-what-a-page-remembers.md))

<a id="allocation"></a>
**Allocation.** Setting aside space in the [heap](#heap) for a new value. In
Quokka it is a *bump*: take the next free words and move the mark along. No
searching, no free list — a gift from the [copying collector](#copying-collector).
([5](part-1-substrate/05-objects-in-the-heap.md))

<a id="anaphoric-macro"></a>
**Anaphoric macro.** A macro that deliberately introduces a binding the
caller can see — `(aif (lookup x) (greet it))`, where `it` is the macro's
doing. The useful case that [hygiene](#hygiene) makes awkward, and one reason
Common Lisp did not adopt it. ([17](part-2-reading-and-running/17-why-macros-matter.md))

<a id="apply"></a>
**apply.** Calls a function with a list of arguments — `(apply #'+ 1 '(2 3))`
is `(+ 1 2 3)`. Intercepted by the evaluator rather than implemented as a
primitive, because making a call is the machine's business. The last argument
is shared, not copied. ([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="aref"></a>
**aref.** Reads the element of a vector or string at an index, in one step
rather than by walking. Common Lisp calls both of them vectors, so one
function serves both, although one holds traced references and the other raw
character codes. ([19](part-2-reading-and-running/19-things-with-an-index.md))

<a id="array-header"></a>
**Array header.** A small heap object in front of a [simple array](#simple-array) that holds an array's elements, recording the array's dimensions, its fill pointer, where in the simple array its elements start, and whether it is displaced or adjustable. Rust's `aref` and `length` look through it. ([55](part-6-self-hosting/55-arrays.md))

<a id="association-list"></a>
**Association list.** A list of pairs, `((x . 1) (y . 2))`, searched from the front for a key, so that a pair added in front hides an older one with the same key. The textbook way to keep an interpreter's variables, which Quokka's interpreter does not use. ([10](part-2-reading-and-running/10-functions-and-scope.md))

<a id="backquote"></a>
**Backquote.** The template notation for building list structure: `` ` `` marks
a template, `,` a hole filled by evaluating something, `,@` a hole filled by
splicing a list's elements in. Handled entirely by the [reader](#reader), which
turns it into ordinary `cons`, `append` and `quote` calls — so it is not a
[special operator](#special-operator) and costs nothing at run time. Also
called *quasiquotation*, after Quine's corner quotes. ([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="backtrace"></a>
**Backtrace.** The calls in progress at some moment, innermost first, each with its function and the arguments it was called with: how a program got to where it failed. In Quokka every [call frame](#call-frame) keeps its call so that a backtrace can be read, and `quokka-debug:print-backtrace` prints one a line, `0: (FOO 1 2)`, as SBCL's does. ([86](part-10-frames/86-frames-keep-their-calls.md))

<a id="base"></a>
**Base.** In a [three-way merge](#three-way-merge), the text both sides started from. Quokka keeps one for each file of a system's [home](#home): what the file held when the world last wrote or read it. ([143](part-15-environment/143-a-home-on-the-disk.md))

<a id="baseline"></a>
**Baseline.** A file of what a test should print, kept beside it and compared with what it does print. Each of Quokka's differential test files has one, written by SBCL, and every way of running the file must print it. ([12](part-2-reading-and-running/12-agreeing-with-something-else.md), [33](part-5-the-image/33-two-evaluators-one-answer.md))

<a id="bignum"></a>
**Bignum.** An integer too large to fit in one machine word, stored in the heap
as several. Contrast [fixnum](#fixnum). ([47](part-6-self-hosting/47-bignums.md))

<a id="bindings-vector"></a>
**Bindings vector.** A vector each [process](#process) has, with a cell for every symbol that has ever been bound dynamically, holding the process's own value of that variable, or a marker when the process has not bound it and sees the global value. A register holds the running process's vector, so a switch between processes changes one register. SBCL keeps the same in [thread-local storage](#thread-local-storage). ([35](part-6-self-hosting/35-variables-that-follow-the-call.md), [105](part-13-presentations/105-a-value-cell-for-each-process.md))

<a id="bit-vector"></a>
**Bit vector.** A vector whose elements are 0 or 1, written `#*1011`. Quokka packs 64 to a word. ([55](part-6-self-hosting/55-arrays.md))

<a id="blocking"></a>
**Blocking.** Stopping until something outside answers — a file is read, a
packet arrives. A program that blocks is fine; a *VM* that blocks inside a step
freezes everything above it. Quokka's computations block by leaving a
[request](#host) in the heap and ending the [slice](#slice); the VM itself
never waits. ([31](part-5-the-image/31-asking-the-outside-world.md))

<a id="boa-constructor"></a>
**BOA constructor.** A [defstruct](#defstruct) constructor whose parameters are slot names taken "by order of arguments" rather than as keywords: `(:constructor make-point (x y))` makes `(make-point 1 2)`. A parameter that gives no default takes the slot's own initial value (CLHS 3.4.6). ([61](part-6-self-hosting/61-structures.md))

<a id="bootstrap-rule"></a>
**Bootstrap rule.** While the interpreted compiler compiles a file, a macro the file defines must be installed in the interpreter before the forms that use it are compiled, because the compiler calls the macro's expander and the compiler is interpreted code. Compile time and run time are different times, and during the bootstrap they are served by different evaluators. ([29](part-4-the-compiler/29-compiling-a-whole-file.md))

<a id="bootstrapping"></a>
**Bootstrapping.** Building a crude version of something, using it to build a better one, and then no longer needing the crude version. Quokka's compiler is written in Lisp, so a slow tree-walking interpreter in Rust runs it once — after which the compiler exists as bytecode and the slow path is never used again. ([The bootstrap](the-bootstrap.md))

<a id="boxing"></a>
**Boxing.** Storing a value as a separate heap object rather than inside
the word that refers to it. A fixnum or a character is *unboxed* — the word
is the value — while a bignum or a float is *boxed*, so two equal ones can be
two objects. Why `eql` exists beside `eq`. ([45](part-6-self-hosting/45-sequences.md), [48](part-6-self-hosting/48-floats.md))

<a id="branch-relaxation"></a>
**Branch relaxation.** The pass an assembler needs when instructions vary in
size: a jump's distance depends on the sizes of the instructions between it and
its target, and those sizes depend on the jump distances, so it iterates until
the two agree. Quokka avoids it by fixing each opcode's operand widths, which
makes an instruction's size a function of its opcode alone. ([24](part-3-compiling/24-why-compile-at-all.md))

<a id="brand"></a>
**Brand.** A lifetime attached to a type purely so the compiler can refuse
certain programs — it points at nothing and exists at compile time only. Quokka
uses one to make it impossible to hold a value across a garbage collection.
([4](part-1-substrate/04-rooting.md))

<a id="byte-specifier"></a>
**Byte specifier.** What `(byte size position)` returns: the name of a field of SIZE bits in an integer, starting POSITION bits from the least significant. Not eight bits, despite the name. `ldb` reads such a field and `dpb` replaces it; in Quokka, as in SBCL, a byte specifier is a cons of the two numbers. ([57](part-6-self-hosting/57-bit-fields.md))

<a id="byte-vector"></a>
**Byte vector.** A vector of element type `(unsigned-byte 8)`, which Quokka keeps packed, eight bytes to a word, as a raw object the collector copies without looking inside. Before chapter 106 such a vector took a whole word for each byte. ([106](part-13-presentations/106-bytes-and-doubles.md))

**Browser.** The viewer that lists the world's packages and the definitions in each, under a heading for each kind, Smalltalk's system browser with Lisp's packages for its columns. ([132](part-15-environment/132-the-browser.md))

<a id="bundler"></a>
**Bundler.** A program that joins the scripts of a web page into one, wrapping each in a function so that its private names stay its own. An exported Quokka page needs it because a page opened from a disk may not import a script from the file beside it. ([140](part-15-environment/140-an-application-as-a-web-page.md))

<a id="bytecode"></a>
**Bytecode.** A compact artificial instruction set that a [VM](#vm) executes, rather than the machine's own instructions. Smaller and more portable than compiling to real machine code, and much faster than re-reading the source each time. The VM that runs it is Rust and deliberately dumb; the compiler that produces it is Lisp. Chapter 24 is the plan and chapter 25 the machine. ([24](part-3-compiling/24-why-compile-at-all.md))

<a id="cache-value"></a>
**Cache value.** A summary of what a piece of output shows, kept with it so that the output is drawn again only when the summary changes. CLIM's `updating-output` takes one; Quokka's tile frames use `viewer-frame-cache-value`. ([112](part-13-presentations/112-objects-on-the-screen.md))

<a id="call-frame"></a>
**Call frame.** The record the bytecode machine keeps on its stack for one call while it runs: where to return to and what the caller was doing, and since #130 the call itself, the callee and its arguments as passed. Not the interpreter's [frame](#frame), which is one pending step of an evaluation. ([25](part-3-compiling/25-a-machine-made-of-instructions.md), [86](part-10-frames/86-frames-keep-their-calls.md))

<a id="call-method"></a>
**Call-method.** An operator that exists only inside an [effective method form](#effective-method-form): `(call-method m next-methods)` calls the method `m`, whose `call-next-method` then reaches the first of NEXT-METHODS. Its companion `(make-method form)` stands for a method made of FORM. In Quokka both are local macros of the compiled effective method. ([77](part-7-objects/77-method-combination.md))

<a id="canonical-type"></a>
**Canonical type.** A [type specifier](#type-specifier) rewritten into a standard form, so that two specifiers naming the same set of objects are written the same way. Quokka's, like SBCL's *ctypes*, divide the world into disjoint [kinds](#kind) and say for each kind which of its objects the type holds; `subtypep` then asks whether *A and not B* is empty. ([72](part-7-objects/72-what-is-a-type.md))

<a id="capture-variable-capture"></a>
**Capture (variable capture).** A [macro](#macro) binding a name that the
caller also uses, so the caller's variable silently disappears inside the
expansion. The classic macro bug; Common Lisp's cure is to bind a
[gensym](#gensym) instead, and Scheme's is [hygiene](#hygiene). ([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="car"></a>
**car.** The first slot of a [cons cell](#cons-cell) — the item. The name is
an abbreviation of an IBM 704 instruction from 1958 and means nothing now. Read
it as "first". ([Preface](what-has-to-be-built.md))

<a id="cdr"></a>
**cdr.** The second slot of a [cons cell](#cons-cell) — the rest of the list.
Pronounced "could-er". Read it as "rest".
([Preface](what-has-to-be-built.md))

<a id="change-set"></a>
**Change set.** A named group of changes to definitions, made for one task and exported or shared as a unit. The idea is Smalltalk's. Quokka's [commits](#commit) are not yet grouped into change sets. ([The environment, on paper](looking-ahead/the-environment-on-paper.md))

<a id="change-class"></a>
**`change-class`.** The Common Lisp function that gives an existing instance another class, keeping it the same object: slots both classes have keep their values, and the generic function `update-instance-for-different-class` fills the rest. ([76](part-7-objects/76-changing-classes.md))

<a id="channel"></a>
**Channel.** A queue between threads, through which one thread sends values and another receives them, so that they communicate instead of sharing variables under a lock: Go's model, after Hoare's *Communicating Sequential Processes*. An unbuffered channel is a meeting place, where a sender waits until a receiver has taken the value; a buffered one holds a few. ([92](part-11-processes/92-channels.md))

<a id="character-encoding"></a>
**Character encoding.** A rule for writing characters' numbers as bytes. *UTF-32* uses four bytes for every character; *UTF-8* uses one for ASCII and two to four for the rest, which is compact but means finding the *n*th character takes a scan; [Latin-1](#latin-1) uses one byte and covers only 256 characters. ([37](part-6-self-hosting/37-eight-characters-to-a-word.md))

<a id="checkpoint"></a>
**Checkpoint.** Folding a [journal](#journal) into a new [snapshot](#snapshot): make the snapshot, check it, switch to it, and only then drop the journal entries it holds, so that a crash at any moment leaves a world that can be opened. The page checkpoints a world once it has been idle for a second and a half, and at the latest thirty seconds after the first change it would save. The term is from databases. ([117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="cheney-s-algorithm"></a>
**Cheney's algorithm.** The [copying collector](#copying-collector) Quokka uses.
Its distinguishing trick is needing no extra memory to keep track of its work:
the objects it has already copied *are* the list of things still to examine.
([6](part-1-substrate/06-cheneys-algorithm.md))

<a id="class"></a>
**Class.** In CLOS, an object that names a kind of object and says what slots its instances have; every Lisp object has one, which `class-of` returns. A class is itself an instance of a [metaclass](#metaclass). ([73](part-7-objects/73-classes.md))

<a id="class-precedence-list"></a>
**Class precedence list.** One total order of a class and all its superclasses, keeping every class's request to come before its superclasses and those in the order it lists them: a topological sort (CLHS 4.3.5). It decides which superclass wins when two define the same slot or method. ([73](part-7-objects/73-classes.md))

<a id="closure"></a>
**Closure.** A function together with the scope it was written in. Capturing that scope is what lets `(lambda (x) (+ x n))` still know what `n` is after the call that bound `n` has returned. ([10](part-2-reading-and-running/10-functions-and-scope.md))

<a id="code-generation"></a>
**Code generation.** The part of a compiler that turns an analysed form into
instructions — the dispatch on the shape of a form that most of a compiler
turns out to be. ([28](part-4-the-compiler/28-a-compiler-in-the-language-it-compiles.md))

<a id="cold-build"></a>
**Cold build.** Making a world from nothing, from outside it: Quokka's `boot::build_image`, in Rust, with the interpreter. Contrast the *warm rebuild*, in which a running world remakes itself from its own source. The term is SBCL's, whose build makes a *cold core*. ([41](part-6-self-hosting/41-the-image-rebuilds-itself.md))

<a id="collection"></a>
**Collection.** One run of the [garbage collector](#garbage-collection). ([3](part-1-substrate/03-what-is-alive.md))

<a id="command"></a>
**Command.** An ordinary function with a description beside it: what it applies to, its label, its keys, whether it is in its viewer's command bar, and when it makes sense. Defined with `define-command`, it is reached by a button, a key, a menu and the command line. From CLIM. ([112](part-13-presentations/112-objects-on-the-screen.md))

<a id="command-line"></a>
**Command line.** The one-line editor under the tiles, where a [command](#command) is run by typing its name, such as `Step Forward`, on the tile that last had the focus. From Genera's command processor. ([112](part-13-presentations/112-objects-on-the-screen.md), [125](part-14-tables/125-commands-that-take-more.md))

<a id="command-loop"></a>
**Command loop.** The environment's top level: wait for an event, give it to the viewer it is for, redraw what changed, and wait again. Only the command loop touches output records; another process posts work to it. A listener form runs in a thread of its own, and when it reads a line it asks the command loop for an editor and parks until Enter. ([96](part-12-display/96-output-records.md), [110](part-13-presentations/110-the-command-loop-keeps-turning.md))

<a id="command-table"></a>
**Command table.** The table of the [commands](#command) a program understands, from which its keys, menus and command line are worked out. Genera's Help key listed the command table in force; Quokka's is `%commands`, and its help viewer lists it, so a command anyone defines is listed at once. ([135](part-15-environment/135-help.md))

<a id="commit"></a>
**Commit.** A message and a number given to the state of one system's definitions, so that there is something to come back to. In Quokka, as in Smalltalk, the world runs what was installed and a commit only marks it; in Git's order an edit is a draft until committed. A commit keeps the definition objects that were current, which are never changed, so it copies nothing. See [rolling back](#rolling-back). ([138](part-15-environment/138-commits-and-save-points.md))

<a id="compare-and-swap"></a>
**Compare-and-swap.** One indivisible step that changes a place to a new value only if the place still holds an expected old value, and answers what it held. When two threads try at once, exactly one succeeds and the other sees what the first wrote, so it settles a race without a lock. Quokka's `%compare-and-swap-svref` is one primitive, which no process switch can interrupt; the [mutex](#mutex) and the wait queue are built on it. ([91](part-11-processes/91-threads.md), [104](part-13-presentations/104-waiting-that-parks.md))

<a id="compiler-macro"></a>
**Compiler macro.** An optional rewrite of calls to a global function, applied by the compiler before it compiles the call: `(define-compiler-macro square (&whole form x) (if (numberp x) (* x x) form))` turns `(square 5)` into `25` and leaves `(square y)` alone by returning its own form. The function itself is unchanged and still callable. Quokka's compiler applies them, except where a local function of the same name is in scope. ([53](part-6-self-hosting/53-compiling-on-request.md))

<a id="completion-of-names"></a>
**Completion (of names).** Finishing a half-typed name from the names that exist, on a key such as Tab: one candidate is inserted, several are offered in a list. Quokka's matches by hyphenated parts too, so `m-v-b` finds `multiple-value-bind`, as Zmacs did. ([119](part-13-presentations/119-help-while-you-type.md))

<a id="completion-queue"></a>
**Completion queue.** A place where a program leaves requests and the system
leaves answers, so that neither has to wait for the other. Linux's io_uring and
Windows' I/O completion ports are built this way, and so is Quokka's [host](#host) interface, in which each process holds its own request and a host answers the waiting ones in any order. Also called the [proactor](#proactor) pattern.
([31](part-5-the-image/31-asking-the-outside-world.md), [94](part-12-display/94-a-screen-the-world-does-not-own.md))

<a id="condition"></a>
**Condition.** An error, or any other noteworthy situation, as an *object* a
program can catch rather than something that ends the computation. Quokka's
first conditions had a type symbol, a message and some data; since phase 3 a
condition is an instance of its [condition class](#condition-class), with slots,
as in Common Lisp. The word is not "exception" on purpose: a condition is
signalled before the stack unwinds, so a handler can in principle repair
things and resume. ([20](part-2-reading-and-running/20-errors-you-can-catch.md), [79](part-8-conditions/79-conditions-are-objects.md))

<a id="condition-class"></a>
**Condition class.** A class whose instances are conditions, made by `define-condition` and of metaclass `condition-class`. It has slots, readers and superclasses as a standard class does, but a condition is not a `standard-object`, and a condition class can have only condition classes as superclasses. ([79](part-8-conditions/79-conditions-are-objects.md))

<a id="conformance-test-suite"></a>
**Conformance test suite.** A large collection of tests that checks an implementation against a standard rather than against its own intentions. Common Lisp's is *ansi-test*, some seventeen thousand tests written by Paul Dietz from 2002 on, organised by the chapters of the standard. Quokka runs fourteen of its groups. ([49](part-6-self-hosting/49-ansi-test.md))

<a id="cons-cell"></a>
**Cons cell.** The two-slot box Lisp builds lists out of: a [car](#car) and a
[cdr](#cdr). Two words in the heap, with no header, because its type is known
from the reference that points at it. "Cons" is short for "construct".
([1](part-1-substrate/01-one-word-for-everything.md),
[5](part-1-substrate/05-objects-in-the-heap.md))

<a id="console-input-stream"></a>
**Console input stream.** The stream a world reads what a person types from: a string stream over the last line the host gave it, which asks the host for another line (`%read-console`) when a read reaches its end. It is `*standard-input*`, and the two-way streams `*terminal-io*`, `*debug-io*` and `*query-io*` read from it. ([88](part-10-frames/88-reading-the-console.md))

<a id="constant-variable"></a>
**Constant variable.** A variable whose value never changes: `t`, `nil`, every keyword, and any name `defconstant` defines, such as `pi`. Binding or assigning one is refused; Quokka's compiler refuses it with a `program-error`. ([51](part-6-self-hosting/51-symbol-cells.md))

<a id="constituent-trait"></a>
**Constituent trait.** A property a character keeps whatever its [syntax type](#syntax-type): whether it is a letter, a digit, a package marker, or *invalid*. An invalid character (whitespace, backspace, rubout) may not appear unescaped in a token, and reading one there signals `reader-error`. ([58](part-6-self-hosting/58-the-readers-last-gaps.md))

<a id="constructor"></a>
**Constructor.** A function that makes an object of a type. `defstruct` writes one for each structure, such as `make-point` ([21](part-2-reading-and-running/21-records.md), [61](part-6-self-hosting/61-structures.md)). In CLOS, after PCL, a constructor is a function made once for a [plain class](#plain-class) that makes and fills its instances from a plan, without calling `initialize-instance` and `shared-initialize` ([101](part-13-presentations/101-measured-for-being-right.md), [114](part-13-presentations/114-where-the-time-went.md)).

<a id="content-hash"></a>
**Content hash.** A hash computed from what a key contains rather than where it lives, so that two equal keys that are different objects meet in one bucket. Quokka's looks a bounded way into conses and vectors, and gives an object with nothing but its identity a number for its type, so the collector moving it never changes the hash. It is also `sxhash`. ([59](part-6-self-hosting/59-hash-tables-finished.md))

<a id="context-switch"></a>
**Context switch.** Changing which of several things the machine works on by saving the state of the one that stops and loading the state of the next: an operating system saves one process's registers and loads another's. Quokka switches desktops this way, keeping the shown desktop's tree, zoom and focus in the variables every part of the environment already reads. ([134](part-15-environment/134-desktops.md))

<a id="continuation"></a>
**Continuation.** What remains to be done after the current computation finishes. In Quokka's interpreter they are [frames](#frame) on the evaluator's stack, ordinary heap objects rather than an abstraction. The compiled machine's [call frames](#call-frame) are the same idea, and the debugger shows them. ([9](part-2-reading-and-running/09-what-a-form-means.md), [86](part-10-frames/86-frames-keep-their-calls.md), [89](part-10-frames/89-the-debugger.md))

<a id="control-string"></a>
**Control string.** The template `format` fills in: text with directives in
it, each starting with `~`. `"~A has ~D item~:P"` is one. It is a small
program, with loops (`~{`) and conditionals (`~[`), which Quokka parses into
a tree and then runs. ([46](part-6-self-hosting/46-format.md))

<a id="cooperative-multitasking"></a>
**Cooperative multitasking.** Sharing one processor among several programs by having each give control back of its own accord, as Windows did before 95 and the classic Mac OS until OS X. One program that does not give way hangs everything. Quokka's machine gives way to the browser at the end of each [slice](#slice); its own processes are [preempted](#preemption). ([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md), [90](part-11-processes/90-taking-turns.md))

<a id="copying-collector"></a>
**Copying collector.** A [garbage collector](#garbage-collection) that reclaims
memory by copying everything still wanted into a fresh region and abandoning the
old one. The garbage costs nothing to reclaim — you simply stop using the space
it was in. ([6](part-1-substrate/06-cheneys-algorithm.md))

<a id="deadlock"></a>
**Deadlock.** Every process waiting for another, so that none will ever go on. Quokka's scheduler finds one when the last process that could run parks and nobody waits on the host, and signals `thread-deadlock` in the main thread. ([104](part-13-presentations/104-waiting-that-parks.md), [129](part-14-tables/129-the-rolodex-as-a-test.md))

<a id="debounce"></a>
**Debounce.** Doing something a moment after the last of a run of changes, each change pushing the moment back, so that a burst costs one action, not one each. Alone it never acts while changes keep coming, so the page's checkpoint also has a ceiling, a time after the first change by which it acts anyway. ([117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="debugger"></a>
**Debugger.** The program that takes over when an error is not handled: it shows the condition, the restarts and the stack, and lets the person evaluate forms where the error happened, choose a restart, return from a frame, or redefine a function and [retry its frame](#retrying-a-frame). Quokka's debugger answers like SBCL's, with a `0]` prompt, at a terminal and in the [listener](#listener), where it can also be shown in a tile. ([89](part-10-frames/89-the-debugger.md), [141](part-15-environment/141-the-debugger-in-a-tile.md))

<a id="declaration"></a>
**Declaration.** Information about a program written at the start of a body, `(declare ...)`: that a variable is unused, holds a fixnum, or should be fast. An implementation may ignore every kind except `special`, which makes a variable dynamic for one binding or one region of code. ([50](part-6-self-hosting/50-first-gaps.md))

<a id="definition"></a>
**Definition (object).** What a world keeps of a defining form evaluated at its top level: the kind and name, the form, the text it was written as with the comments directly above it, the file and position it came from, and the definitions it replaced, as versions. The first layer of the environment's database of definitions. ([84](part-9-definitions/84-definitions-keep-their-source.md))

**Definition editor.** A viewer that holds one definition's text, to be changed for as long as you like and then installed with Cmd-Enter, which runs the text in the listener, read in the definition's package. ([131](part-15-environment/131-an-editor-for-one-definition.md))

<a id="defstruct"></a>
**defstruct.** Defines a record type from one line: a constructor, a
predicate, an accessor per slot that `setf` can write, and a copier. A macro
that writes ten functions, and the clearest demonstration of what macros are
for. In tier 0 a structure was a vector with the type name in the first
slot; since step Z it is a heap object of its own whose first slot is its
[layout](#layout), and `defstruct` has all its options, `:include` among
them. ([21](part-2-reading-and-running/21-records.md), [61](part-6-self-hosting/61-structures.md))

<a id="defun"></a>
**defun.** Makes a function and puts it in a [symbol](#symbol)'s *function* cell. In Common Lisp it is a macro, and in Quokka it has been one, in the prelude, since chapter 16. Before that it was a special operator, because Quokka had no [macros](#macro) yet. ([10](part-2-reading-and-running/10-functions-and-scope.md), [16](part-2-reading-and-running/16-the-prelude.md))

<a id="delimiter"></a>
**Delimiter.** A character that marks where something begins or ends. To the reader, the whitespace or terminating [reader macro](#reader-macro) character that ends a [token](#token); in the listener's editor, a parenthesis, which the page draws bold and green with its partner, or bold and red while it has none. ([58](part-6-self-hosting/58-the-readers-last-gaps.md), [119](part-13-presentations/119-help-while-you-type.md))

<a id="describe"></a>
**`describe`.** The function that writes a description of an object for a person to read, by calling the generic function `describe-object`, whose methods a program can add for its own classes. The text is left to each implementation. ([75](part-7-objects/75-printing-objects.md))

<a id="designator"></a>
**Designator.** An object that stands for another of a given kind, so a
function can accept either. A *string designator* is a string, a symbol (its
name) or a character (a string of one); `string` turns any into a string.
([45](part-6-self-hosting/45-sequences.md))

<a id="desktop"></a>
**Desktop.** A named arrangement of viewers that you switch between, one per task: a tree of tiles with its zoom, its focus and its layout's slots. The idea is *Rooms*, built for Interlisp-D at Xerox PARC in 1986. A strip above the tiles shows the desktops, F8 and Shift-F8 move between them, and *Start Application* opens a [system](#system)'s main view on one of its own. ([The environment, on paper](looking-ahead/the-environment-on-paper.md), [126](part-14-tables/126-slots.md), [134](part-15-environment/134-desktops.md), [136](part-15-environment/136-systems.md))

<a id="devtools-protocol"></a>
**DevTools protocol.** The messages a browser's developer tools send it to inspect and drive a page: open one, evaluate an expression in it, reload it, crash it. A test can send them too, which is how the page with storage is tested in a real browser. ([117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="dialog"></a>
**Dialog.** A question shown over a [viewer](#viewer) with buttons to answer it. In Quokka a command with `:confirm` shows one instead of running, and its first button runs the command, since nothing may wait for the answer. ([125](part-14-tables/125-commands-that-take-more.md))

<a id="differential-testing"></a>
**Differential testing.** Running the same test on several implementations and requiring them to agree. You need not know the right answer — only notice a disagreement, which takes your own understanding out of the loop. Quokka runs each Lisp file interpreted and compiled, natively and under WebAssembly, and on SBCL. ([12](part-2-reading-and-running/12-agreeing-with-something-else.md), [33](part-5-the-image/33-two-evaluators-one-answer.md))

<a id="directive"></a>
**Directive.** One instruction in a `format` [control string](#control-string): a tilde, perhaps some parameters, and a character. `~A` prints the next argument, `~D` prints it as a decimal integer, `~%` starts a new line. Quokka parses a control string's directives into a tree of records and then runs it. ([46](part-6-self-hosting/46-format.md))

<a id="discriminating-function"></a>
**Discriminating function.** The function a generic function runs when called: it finds the classes of the required arguments, looks up the effective method for them in a cache, and computes it on a miss. ([74](part-7-objects/74-generic-functions.md))

<a id="dispatch-epoch"></a>
**Dispatch epoch.** A marker that changes whenever a class is defined, or a method is added to one of the few generic functions that other caches are worked out from. A generic function's cache remembers the epoch it was filled in, and is emptied when it finds the epoch has moved. Quokka's epoch is a fresh cons each time, compared with `eq`, because a counter would make two rebuilt worlds differ. ([74](part-7-objects/74-generic-functions.md))

<a id="displaced-array"></a>
**Displaced array.** An array with no elements of its own, which shares another array's, starting at an offset: writing through either is seen through both. ([55](part-6-self-hosting/55-arrays.md))

<a id="display-protocol"></a>
**Display protocol.** The messages a world sends the page that shows it, saying what to draw and what changed, and the events the page sends back, saying what the person did. In Quokka both are S-expressions, carried by two host requests, `%display` and `%await-event`. ([94](part-12-display/94-a-screen-the-world-does-not-own.md))

**Distinguished form.** One of the forms a macro takes before its body: a `defun`'s name and lambda list, a `let`'s bindings, a `when`'s test. An editor indents them apart from the body, which goes two columns in; it learns where the body starts from a table for the standard operators and, for any other macro, from where `&body` comes in its lambda list. `&body` means the same as `&rest` to the compiler and exists to tell tools exactly this (CLHS 3.4.4). The name is SLIME's. ([119](part-13-presentations/119-help-while-you-type.md))

<a id="diverse-double-compiling"></a>
**Diverse double-compiling.** Compiling a compiler's source with two *different* compilers and comparing the results, as a defence against a compiler that hides something in itself (Wheeler, 2005). Quokka's C1 (compiled by the interpreted compiler) against C2 (by the compiled one) is a small instance. ([42](part-6-self-hosting/42-the-fixpoint.md))

<a id="documentation-string"></a>
**Doctest.** A test whose text is a document: the examples printed in it are run, and what they give is compared with what the document says. The name is that of Python's module for it. Quokka's first two tutorials are tested this way. ([142](part-15-environment/142-two-tutorials-to-the-end.md))

**Documentation string.** A string at the start of a function's body, or in a class or variable's definition, that says what it does; `documentation` gives it back. A string that is a function's whole body is the value it returns instead (CLHS 3.4.11). A command's is its function's, and the help shows it. ([84](part-9-definitions/84-definitions-keep-their-source.md), [135](part-15-environment/135-help.md))

<a id="dotted-pair"></a>
**Dotted pair.** A [cons cell](#cons-cell) whose [cdr](#cdr) is not a list, written `(a . b)`. A list is the common case of a cons cell, not the only one; the dot is how you write the general case. Also called an *improper list*. ([8](part-2-reading-and-running/08-text-becomes-structure.md))

<a id="dynamic-extent"></a>
**Dynamic extent.** Found by searching the stack at run time rather than by looking at the source. `catch` and `throw` work this way, so a function can abandon a computation on behalf of a caller it has never heard of. Contrast [lexical](#lexical-scope). ([14](part-2-reading-and-running/14-leaving-early.md))

<a id="effective-method"></a>
**Effective method.** The applicable methods of one call, ordered and combined into a single function, under standard method combination the around, before, primary and after methods. ([74](part-7-objects/74-generic-functions.md))

<a id="effective-method-form"></a>
**Effective method form.** The Lisp form that the body of a long-form `define-method-combination` returns, saying with [call-method](#call-method) how one call's methods are to be run. Quokka compiles it, once per cache miss, into the [effective method](#effective-method). ([77](part-7-objects/77-method-combination.md))

<a id="environment"></a>
**Environment.** The chain of scopes a name is looked up in: innermost first, then outward, then the symbol's own value cell for globals. ([10](part-2-reading-and-running/10-functions-and-scope.md))

<a id="eql-equal-equalp"></a>
**eql, equal, equalp.** Common Lisp's equalities, from strictest to
loosest after `eq` (identity): `eql` also compares numbers and characters by
value; `equal` compares conses and strings by content; `equalp` also ignores
case and compares vectors element by element.
([45](part-6-self-hosting/45-sequences.md))

<a id="eval-when"></a>
**eval-when.** Says whether a form runs at compile time, load time, or when executed. Looks obscure and is load-bearing: it is how a macro defined in a file exists by the time a later form in that file is compiled, and therefore how self-hosting is possible at all. ([13](part-2-reading-and-running/13-the-special-operators.md))

<a id="evaluator"></a>
**Evaluator.** The part of a runtime that actually executes a program.
([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md))

<a id="event"></a>
**Event.** Something the person did, a key pressed or text edited, sent by the page to the world as an S-expression such as `(:key :target 17 :key "Enter")`. ([94](part-12-display/94-a-screen-the-world-does-not-own.md))

<a id="event-loop"></a>
**Event loop.** The loop at the heart of a browser tab, and of most programs with a user interface: take the next thing to do from a queue (a key pressed, a timer firing, some data arriving), run the code for it to the end, and take the next. While one piece of code runs, the page neither repaints nor reacts, which is why Quokka runs in [slices](#slice). ([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md), [31](part-5-the-image/31-asking-the-outside-world.md))

<a id="export"></a>
**Export.** A [system](#system) written out so that it can leave its world: in Quokka, one file for each of its packages, a file that loads them, and the values of the variables marked `save-with-value`. Private objects are refused and private stores are written empty. Not to be confused with `export`, the function that makes a symbol [external](#external-symbol). ([139](part-15-environment/139-a-system-written-as-files.md))

<a id="expander"></a>
**Expander.** The function behind a [macro](#macro): given the macro form and the environment it is expanded in, it returns the form to use instead. Common Lisp defines it as a function of exactly those two arguments, which `macro-function` returns; the macro's lambda list takes the form apart inside it. Quokka's expanders took only the argument forms until step AC, which is why `&whole` was missing. ([64](part-6-self-hosting/64-what-a-macro-is-given.md))

<a id="explicit-control-evaluator"></a>
**Explicit-control evaluator.** An evaluator built as a machine with visible
state — registers and a stack it owns — rather than as a function that calls
itself. The only kind that can stop halfway and resume. The name and the
technique are from *Structure and Interpretation of Computer Programs* §5.4.
([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md))

<a id="external-symbol"></a>
**External symbol.** One of a [package](#package)'s public symbols, written with one colon from outside it (`geometry:area`). The rest are *internal*, reachable with two colons (`geometry::helper`); and a symbol visible because the package *uses* another is *inherited*. `find-symbol` reports which. ([36](part-6-self-hosting/36-whose-symbol-is-it.md))

<a id="fallback"></a>
**Fallback.** What the machine does when a primitive cannot answer: instead
of an error, it calls the matching Lisp function with the same arguments. A
fixnum primitive does this on overflow or given a bignum (`%generic-+` and so
on), and a hash table primitive given a key that `equal` or `equalp` must
compare (`%generic-gethash` and its siblings). The fast path stays in Rust and
the slow path is Lisp. ([47](part-6-self-hosting/47-bignums.md), [59](part-6-self-hosting/59-hash-tables-finished.md))

<a id="fast-path"></a>
**Fast path.** A short route through code for the common case, taken after a cheap test, with the general mechanism kept for the rest. The reader skips its syntax table while no character's type has been changed; `make-array` skips keyword parsing when given only a size. ([55](part-6-self-hosting/55-arrays.md), [58](part-6-self-hosting/58-the-readers-last-gaps.md))

<a id="feature-expression"></a>
**Feature expression.** What `#+` and `#-` test: a keyword, or `and`, `or` and `not` of them, true when the keywords are in `*features*`. It lets one file carry code for several Lisps: `#+sbcl (...)` is read only on SBCL. ([50](part-6-self-hosting/50-first-gaps.md))

<a id="fetch-decode-execute"></a>
**Fetch–decode–execute.** The loop a [VM](#vm) runs: read the next
[opcode](#opcode), read however many operand bytes it takes, do the thing,
repeat. Real processors are built around the same three steps. Quokka's loop
also counts down a step budget, so it can stop between instructions (rule 4).
([25](part-3-compiling/25-a-machine-made-of-instructions.md))

<a id="field"></a>
**Field.** A box on the screen to type a value into, bound to a [place](#place): it shows what the place holds and writes what is typed, once its [presentation](#presentation) type accepts it. Text not accepted yet is kept by the field, with a complaint under it, and the place is left alone. ([124](part-14-tables/124-fields.md))

<a id="file-host"></a>
**File host.** A kind of storage a file can be on, named by the host part of a pathname: Quokka's design has the image host, files in the world's heap; the browser host; the local host, the native machine's disk; and remote hosts. Only the image host is built. ([128](part-14-tables/128-files.md))

<a id="fencing-token"></a>
**Fencing token.** A value a writer leaves in the storage when it takes it over, and which every write checks. A writer that was replaced without knowing it finds another's token and is refused. ([144](part-15-environment/144-what-a-page-remembers.md))

<a id="fill-pointer"></a>
**Fill pointer.** An index into a vector saying how many of its elements are in use: `length` answers it, `vector-push` stores at it and moves it on, and the elements after it stay in the vector unseen. ([55](part-6-self-hosting/55-arrays.md))

<a id="fixnum"></a>
**Fixnum.** An integer small enough to be stored directly in one machine word,
with no heap space used. Quokka's are 63 bits. The traditional Lisp word;
contrast [bignum](#bignum).
([1](part-1-substrate/01-one-word-for-everything.md))

<a id="fixpoint"></a>
**Fixpoint.** The self-hosting test: the compiled compiler recompiles its own source, and the output must be identical to what the interpreted compiler produced. A mismatch means compilation changed its own meaning, which is a bug no ordinary test could find. Quokka's holds since step F: every named compiled function is the same in C1, C2 and C3, and C2 and C3 are the same world word for word apart from gensym names. ([The bootstrap](the-bootstrap.md), [42](part-6-self-hosting/42-the-fixpoint.md))

<a id="flat-closure"></a>
**Flat closure.** A [closure](#closure) that copies the values it captured into
itself when it is made, so each one is at a known index rather than found by
walking a chain of scopes. Cheaper to use and more expensive to create, the
opposite trade from the linked environments Quokka uses. The compiler defers them, because they need escape analysis. ([24](part-3-compiling/24-why-compile-at-all.md), [26](part-3-compiling/26-where-is-the-variable.md))

<a id="float-floating-point-number"></a>
**Float (floating-point number).** A number held as a whole number of binary digits, the [significand](#significand), times a power of two, with a sign. Quokka's only float format is the IEEE 754 *double*: 64 bits, with 53 significant binary digits (about 16 decimal ones). Most decimals, 0.1 among them, have no exact binary form, which is why `(+ 0.1 0.2)` is `0.30000000000000004`. ([48](part-6-self-hosting/48-floats.md))

<a id="float-contagion"></a>
**Float contagion.** Common Lisp's rule for mixing a rational with a float in arithmetic: the rational is converted to the nearest float first, so `(+ 1 2.5)` is `3.5`. Comparison is the exception and is exact: `(= (1+ (expt 2 70)) (float (expt 2 70)))` is false. CLHS 12.1.4.1. ([48](part-6-self-hosting/48-floats.md))

<a id="flow-analysis"></a>
**Flow analysis.** Working out, before a program runs, what it can possibly
do — which variables escape, which code is unreachable, whether a `block` is
ever returned from. A compiler's job; Quokka's interpreter does none of it,
which is why a `defun` that uses `return-from` loses its tail calls. ([16](part-2-reading-and-running/16-the-prelude.md))

<a id="forwarding-pointer"></a>
**Forwarding pointer.** A note left behind in the abandoned space during a
[collection](#collection), saying where an object was moved to. It is what stops
a shared object being copied twice and a circular structure looping forever.
([6](part-1-substrate/06-cheneys-algorithm.md))

<a id="frame"></a>
**Frame.** A word with three meanings in this book. In the interpreter, one pending step of an evaluation: "I was in the middle of something, here is how to continue once a value arrives" (see [continuation](#continuation), [9](part-2-reading-and-running/09-what-a-form-means.md)). In the bytecode machine, a [call frame](#call-frame), the record of one call in progress on the stack ([25](part-3-compiling/25-a-machine-made-of-instructions.md), [86](part-10-frames/86-frames-keep-their-calls.md)). On the screen, a [tile](#tile)'s frame: the border around a viewer, with its title and its command bar ([112](part-13-presentations/112-objects-on-the-screen.md)).

<a id="funcall"></a>
**funcall.** Applies whatever a variable *holds*, as opposed to whatever its name denotes as a function. A [Lisp-2](#lisp-2) cannot call a closure stored in a variable without it. ([9](part-2-reading-and-running/09-what-a-form-means.md))

<a id="funcallable-instance"></a>
**Funcallable instance.** An [instance](#instance) that can also be called as a function, which is what a generic function is: it has slots (its name, its methods) and the machine calls the function it holds. In Quokka a heap type of its own, and the one part of CLOS in Rust. ([73](part-7-objects/73-classes.md))

<a id="function-designator"></a>
**Function designator.** An object that stands for a function wherever one is wanted: the function itself, or a symbol, meaning its global function. Why `(funcall 'car x)` and `:test 'eql` work. ([50](part-6-self-hosting/50-first-gaps.md))

<a id="future"></a>
**Future.** A value that is still being computed: an object you get at once, which gives the value when you ask for it, waiting if it is not ready. Quokka's `spawn-task` answers with a [channel](#channel) that receives the task's value, which is how Go writes a future. ([92](part-11-processes/92-channels.md))

<a id="garbage-collection"></a>
**Garbage collection.** Working out automatically, while a program runs, which
values it can no longer reach, and reclaiming their memory. The program never
says "I am finished with this"; it is deduced from what is still reachable.
([3](part-1-substrate/03-what-is-alive.md))

<a id="generalised-boolean"></a>
**Generalised boolean.** Any value used as a truth value: nil is false and
everything else true. `(string< "ab" "abc")` answers 2, the position where the
strings differ — true, and informative. ([45](part-6-self-hosting/45-sequences.md))

<a id="generation-of-a-compiler"></a>
**Generation (of a compiler).** One complete build of a compiler by the previous one. Quokka's cold build makes C1; C1 rebuilding itself makes C2; C2 makes C3. A *bootstrap stage*, in GCC's term. Comparing generations is how a self-compiling compiler is checked. ([41](part-6-self-hosting/41-the-image-rebuilds-itself.md))

<a id="generational-collector"></a>
**Generational collector.** A collector that exploits the fact that most values
die young, by examining recently created ones often and long-lived ones rarely.
Faster than copying everything each time, and more complicated. Not built: we decided (#86) to build one when a collection of a real world is measured at more than 16 milliseconds. ([6](part-1-substrate/06-cheneys-algorithm.md))

<a id="generic-function"></a>
**Generic function.** A function whose code is chosen at each call by the classes (or identity) of its arguments, from the methods defined for it. ([74](part-7-objects/74-generic-functions.md))

<a id="gensym"></a>
**gensym.** A function returning a fresh [uninterned symbol](#uninterned-symbol),
named `G1`, `G2` and so on, or with a prefix of your choosing (`FOO12`).
Macros use it for temporary bindings, because a
symbol that is not in the [obarray](#obarray) cannot be named by anything the
caller writes — so it cannot be [captured](#capture-variable-capture). The
number comes from the special variable `*gensym-counter*`, which a program may
bind; until step Y it was a primitive with its counter in Rust. ([15](part-2-reading-and-running/15-code-that-writes-code.md), [60](part-6-self-hosting/60-labels-and-limits.md))

<a id="gray-stream"></a>
**Gray stream.** A stream that is an instance of a class a program defines, which the standard stream functions reach through generic functions such as `stream-write-char`. Proposed by David Gray in 1989, never standardised, provided by every implementation; in Quokka in package `QUOKKA-GRAY`. ([95](part-12-display/95-streams-a-program-defines.md))

<a id="green-thread"></a>
**Green thread.** A thread that a language's runtime switches itself, on one processor, instead of asking the operating system for one. Genera's processes and Smalltalk's are green threads, and so are Quokka's [processes](#process). ([90](part-11-processes/90-taking-turns.md))

<a id="handler-bind"></a>
**handler-bind.** Establishes handlers for the extent of a form that run *where* a condition is signalled, with the frames that signalled it still on the stack, and may decline by returning. A handler that wants to stop the computation leaves with a non-local exit of its own. `handler-case` is the special case whose handler unwinds at once. ([80](part-8-conditions/80-handlers-that-do-not-unwind.md))

<a id="handler-case"></a>
**handler-case.** Runs a form, and if a condition is signalled inside it,
hands it to the first clause whose type matches. A [catch](#non-local-exit)
that matches on type instead of identity — the same unwinding, asking a
different question of each frame. ([20](part-2-reading-and-running/20-errors-you-can-catch.md))

<a id="hash-consing"></a>
**Hash consing.** Canonicalising structures so that two structurally equal
objects are also the *same* object, and can therefore be compared by pointer.
[Interning](#interning) is this applied to names. Unsound for anything mutable,
which is why Quokka's literals had to become read-only before sharing them
could even be considered. ([24](part-3-compiling/24-why-compile-at-all.md))

<a id="hash-table"></a>
**Hash table.** A collection that finds a value from a key in roughly one
step rather than by searching. Quokka's hashes a key's *contents* where it has
any (numbers, characters, symbols, strings in an `equal` table), and any other
key by its *address*. The collector moves objects, so an address-based hash is
right only until the next collection: the collector marks a table holding such
a key stale as it moves it, and the table rehashes on its next use. ([19](part-2-reading-and-running/19-things-with-an-index.md), [52](part-6-self-hosting/52-printing-for-another-lisp.md))

<a id="header"></a>
**Header.** The first word of a heap object, saying what kind it is and how many
slots follow. Cons cells have none.
([5](part-1-substrate/05-objects-in-the-heap.md))

<a id="heap"></a>
**Heap.** The region of memory where values too big for a single word live. In
Quokka it is an array of 64-bit words the VM owns.
([3](part-1-substrate/03-what-is-alive.md))

<a id="home"></a>
**Home.** The directory a [system](#system-asdf)'s packages are kept in as files, one for each. A commit writes the files that changed, and `read-system-home` installs what was changed in them. It belongs to a world, not to the program. ([143](part-15-environment/143-a-home-on-the-disk.md))

<a id="homoiconicity"></a>
**Homoiconicity.** A language whose programs are written in its own data
structures — Lisp code *is* a list. It sounds like trivia and is the reason
[macros](#macro) are a list-manipulating program rather than a text
preprocessor. ([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="host"></a>
**Host.** Whatever is running Quokka: the native terminal program, or the
browser tab. The VM may not touch files, clocks or screens itself (rule 2), so
it gets everything from the outside world through its host — by a **host
request**: a record left in the heap that the host reads, answers, and writes
back. ([31](part-5-the-image/31-asking-the-outside-world.md))

<a id="hygiene"></a>
**Hygiene.** The property, in Scheme's macro systems, that names introduced by
a macro are renamed automatically so [capture](#capture-variable-capture)
cannot happen. Quokka follows Common Lisp and does *not* have it: capture is an
error the language lets you make, and [gensym](#gensym) is the cure. ([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="hygienic-macro-expansion"></a>
**Hygienic macro expansion.** Scheme's answer to
[capture](#capture-variable-capture): the expander renames identifiers
introduced by a macro, so they cannot collide with the caller's, and names
*used* by a macro keep the meaning they had where it was written. Kohlbecker's
algorithm (1986). Quokka does not have it; see [gensym](#gensym). ([17](part-2-reading-and-running/17-why-macros-matter.md))

<a id="idle"></a>
**Idle.** Of a world: every process is waiting for the host, and the host has nothing to give it yet, so no slice could do anything. The page stops running slices until the person does something. ([94](part-12-display/94-a-screen-the-world-does-not-own.md))

<a id="ieee-754"></a>
**IEEE 754.** The standard for floating-point arithmetic that nearly every processor follows. It fixes the formats (the 64-bit double among them), the result of `+ - * /` and the square root to the last bit, rounding to nearest with ties to even, and the special values infinity and [NaN](#nan). It does not fix `sin`, `exp` or `log` to the last bit. ([48](part-6-self-hosting/48-floats.md))

<a id="image"></a>
**Image.** The entire contents of a running system, written to a file and
loadable again — not a saved document but a saved *world*, resuming exactly
where it was. Booting means loading one rather than running a build.
([7](part-1-substrate/07-saving-a-world.md))

<a id="image-host"></a>
**Image host.** The [file host](#file-host) whose files are objects in the world's own heap, so that a snapshot of the world keeps them. In Quokka a plain string names a file there, in the browser and at the terminal alike. Interlisp's `{CORE}` device was the same idea. ([128](part-14-tables/128-files.md))

<a id="immediate"></a>
**Immediate.** A value stored entirely in its own word under the tag `101`, referring to nothing: a character, or a marker the machine keeps for itself, such as the unbound marker. A [fixnum](#fixnum) needs no heap object either, but has a tag of its own. `nil` and `t` were immediates in the first design and have been [symbols](#symbol) since chapter 11. Contrast a *reference*, which points into the heap. ([1](part-1-substrate/01-one-word-for-everything.md), [11](part-2-reading-and-running/11-the-trouble-with-nil.md))

<a id="implementation-limit"></a>
**Implementation limit.** A constant with which a Common Lisp tells a program what it may rely on, such as `call-arguments-limit`: an exclusive upper bound, so one more than the most that is guaranteed to work. CLHS sets only minimums. Quokka's are its bytecode's real ceilings, 256 each. ([60](part-6-self-hosting/60-labels-and-limits.md))

<a id="implicit-progn"></a>
**Implicit progn.** A body that is a sequence of forms yielding the last — the bodies of `lambda`, `defun`, `let` and most else. Nobody writes the `progn`; it is what a body means. ([13](part-2-reading-and-running/13-the-special-operators.md))

<a id="incremental-redisplay"></a>
**Incremental redisplay.** Drawing again only the parts of a picture whose inputs changed. CLIM's `updating-output` names a piece of output and says what it depends on, its *cache value*; when the next drawing finds the same piece with an unchanged cache value, the old output is used again without running the code that drew it. ([130](part-14-tables/130-drawing-only-what-changed.md))

<a id="initarg"></a>
**Initarg.** Short for *initialization argument*: a keyword named by a slot's `:initarg` option, which fills the slot when an instance is made, as in `(make-instance 'point :x 3)`. `make-instance` refuses a keyword that no slot and no initialization method accepts. ([73](part-7-objects/73-classes.md), [74](part-7-objects/74-generic-functions.md))

<a id="initform"></a>
**Initform.** A form given by a slot's `:initform` option, evaluated to fill the slot when an instance is made and no [initarg](#initarg) gave it a value. ([73](part-7-objects/73-classes.md))

<a id="ink"></a>
**Ink.** A name for a colour, such as `:accent` or `:error`, which output is written in. The world sends the name; the [theme](#theme), a Lisp object the world sends the page, says what colour it is in a light page and in a dark one. ([96](part-12-display/96-output-records.md), [113](part-13-presentations/113-colours-a-program-can-name.md))

<a id="inline-cache"></a>
**Inline cache.** A remembered answer kept with the key it was found for, so that the next time the key is the same the answer is used without looking again. Deutsch and Schiffman's Smalltalk-80 kept one at each call for method lookup; Quokka keeps one in each generic function ([101](part-13-presentations/101-measured-for-being-right.md), [114](part-13-presentations/114-where-the-time-went.md)) and one in the machine for the running function's code ([120](part-13-presentations/120-the-second-look.md)).

<a id="inspector"></a>
**Inspector.** A viewer that shows an object and a table of its parts, each a [presentation](#presentation) that a click inspects in turn. ([112](part-13-presentations/112-objects-on-the-screen.md))

**Install.** Make a changed definition the one the world runs from the next call, by evaluating its text. Smalltalk calls it *accept*, and Zmacs *Compile Definition*; the old definition becomes a version of the new one. ([131](part-15-environment/131-an-editor-for-one-definition.md))

<a id="instance"></a>
**Instance.** An object of a class `defclass` made, created by `make-instance`. In Quokka a heap object of its own type, holding a [wrapper](#wrapper) and a vector of slot values. ([73](part-7-objects/73-classes.md))

<a id="instruction-selection"></a>
**Instruction selection.** Choosing *which* instructions express a form, when
several would work. `(+ 1 2)` can be a function-cell read and a call, or a
single `PRIM`; both are correct and one is faster, and Quokka's compiler so far
chooses the first ([25](part-3-compiling/25-a-machine-made-of-instructions.md)). Where most of a compiler's
judgement lives, and most of what changes as one improves. ([28](part-4-the-compiler/28-a-compiler-in-the-language-it-compiles.md))

<a id="interning"></a>
**Interning.** Keeping one object per name, so that two reads of `foo` produce the *same* [symbol](#symbol) rather than two equal ones. Without it, `eq` on symbols fails and every variable lookup becomes a string comparison. ([8](part-2-reading-and-running/08-text-becomes-structure.md))

<a id="invariance"></a>
**Invariance.** A property of a type's lifetime parameter meaning it cannot be
silently substituted for a shorter or longer one. Quokka's [brand](#brand) must
be invariant or the guarantee evaporates while everything still compiles.
([4](part-1-substrate/04-rooting.md))

<a id="journal"></a>
**Journal.** A log, kept beside a [snapshot](#snapshot), of every change made since the snapshot was taken, so that replaying it after a crash or a reload gives back what the snapshot lacks. A Quokka world writes two: the [listener journal](#listener-journal) of forms, and the data journal of the [transactions](#transaction) of journalled stores. ([116](part-13-presentations/116-a-store-that-remembers.md), [117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="jump-table"></a>
**Jump table.** A row of jumps, all the same size, one per destination, so
that "go to the *i*th place" becomes "jump to the *i*th row" — arithmetic
instead of a search. The classic way to compile a computed goto, or a `switch`
on small integers. A `tagbody`'s `go` lands on one.
([28](part-4-the-compiler/28-a-compiler-in-the-language-it-compiles.md))

<a id="key-table"></a>
**Key table.** The keys an editor in the page gives the world rather than the browser, announced in advance because the page must decide at once whether the browser may act on a key. ([97](part-12-display/97-the-renderer.md))

<a id="keyword"></a>
**Keyword.** A symbol written with a leading colon, `:foo`, that evaluates
to itself. The colon is punctuation, not part of the name: `(symbol-name :foo)`
is `"FOO"`, and `:foo` is a *different symbol* from `foo` with the same name.
In Common Lisp that is because it lives in the `KEYWORD`
[package](#package). A Quokka symbol also marks a keyword with a number in its home slot, so that Rust can recognise one without knowing what a package is. ([8](part-2-reading-and-running/08-text-becomes-structure.md), [36](part-6-self-hosting/36-whose-symbol-is-it.md))

<a id="keyword-argument"></a>
**Keyword argument.** An argument supplied by name — `(draw 'square :colour
'red)` — rather than by position, so a function can gain an option without
breaking its callers. Matched by [keyword](#keyword), leftmost occurrence
first, and an unrecognised one is an error unless `&allow-other-keys` says
otherwise. ([18](part-2-reading-and-running/18-lambda-lists.md))

<a id="kind"></a>
**Kind (of object).** In Quokka's [canonical types](#canonical-type), one of the disjoint groups every object falls into: integers, ratios, floats, characters, symbols, keywords, conses, arrays, structures, instances (conditions among them), functions and a few more. Because no object is of two kinds, `and`, `or` and `not` on types can be worked out one kind at a time. ([72](part-7-objects/72-what-is-a-type.md))

<a id="label"></a>
**Label.** A name standing for a position in a function's instructions, so
that the compiler can emit a jump before knowing how far it goes. The
assembler resolves them; the compiler uses `gensym` for them, so that a nested
`if` does not collide with itself. ([28](part-4-the-compiler/28-a-compiler-in-the-language-it-compiles.md))

<a id="lambda"></a>
**lambda.** Makes a function with no name. Its body is not evaluated when the `lambda` is — that happens when the function is called, which is why it must be a [special operator](#special-operator). ([10](part-2-reading-and-running/10-functions-and-scope.md))

<a id="lambda-list"></a>
**Lambda list.** A function's parameter list, which in Common Lisp says more
than a list of names: `&optional` parameters with default *forms*, `&key`
parameters supplied by name, supplied-p variables, and `&aux` locals. Quokka
rewrites the whole thing into a simple list plus a `let*` when the closure is
made, so nothing has to be evaluated while arguments are being bound. ([18](part-2-reading-and-running/18-lambda-lists.md))

<a id="latin-1"></a>
**Latin-1.** The [character encoding](#character-encoding) ISO 8859-1: one byte per character, covering Western European text. Its 256 codes are exactly Unicode's first 256, so a Latin-1 byte *is* the character's Unicode number. Quokka packs constant strings in it, eight to a word. ([37](part-6-self-hosting/37-eight-characters-to-a-word.md))

<a id="layout"></a>
**Layout.** The object that describes a structure's type: its name, its slots, the type it includes, how it prints. Every structure holds its layout in its first slot, so asking an object its type is one read, and a type that includes another is found by following the layouts' chain. ([61](part-6-self-hosting/61-structures.md))

<a id="lexical-addressing"></a>
**Lexical addressing.** Resolving a variable to "scope 2, slot 0" ahead of time, so lookup is an index rather than a search. It needs a compiler to assign the numbers: Quokka's interpreter searches its scopes by name, and the compiler emits `LREF depth index`. ([10](part-2-reading-and-running/10-functions-and-scope.md), [24](part-3-compiling/24-why-compile-at-all.md), [26](part-3-compiling/26-where-is-the-variable.md))

<a id="lexical-environment"></a>
**Lexical environment.** What the code around a point in a program means:
which names are variables, local functions, local macros or symbol macros
there. The compiler keeps it as a list of scopes; a macro that asks for it
with `&environment` receives it as an object it can hand to `macroexpand-1`
and `get-setf-expansion`. Empty, it is the *null environment*.
([44](part-6-self-hosting/44-the-last-three.md))

<a id="lexical-scope"></a>
**Lexical scope.** Determined by where something is written, not by what calls it. `block` and `return-from` are lexical, so a `return-from` can only reach a block it can see in the source — which makes it safe and makes it useless across a function boundary. ([14](part-2-reading-and-running/14-leaving-early.md))

<a id="limb"></a>
**Limb.** One fixed-size piece of a bignum, like one digit in a very large
base. Quokka's limbs are 30 bits, least significant first, so that a limb
times a limb plus a carry still fits in a fixnum.
([47](part-6-self-hosting/47-bignums.md))

<a id="lisp-1"></a>
**Lisp-1.** A Lisp where a symbol has one cell shared by variables and functions. Scheme is one; no `funcall` is needed, but functions and variables compete for names. Contrast [Lisp-2](#lisp-2). ([9](part-2-reading-and-running/09-what-a-form-means.md))

<a id="lisp-2"></a>
**Lisp-2.** A Lisp where a [symbol](#symbol) has separate value and function cells, so `(list list)` is legal — the first is the function, the second the variable. Common Lisp is one. Scheme, a *Lisp-1*, has a single cell. ([8](part-2-reading-and-running/08-text-becomes-structure.md))

<a id="listener"></a>
**Listener.** The viewer where you type a form and see its value: the [REPL](#repl) as something on a screen. Quokka's is a transcript of live text. An earlier form can be edited and run again, and it runs as a new entry at the bottom, with the old result struck through. ([98](part-12-display/98-the-listener.md))

<a id="listener-journal"></a>
**Listener journal.** The journal of every form the [listener](#listener) finished: its text, what it printed and its values as text, how it ended, and the answers the host gave it while it ran. Opening a world evaluates each form again with those answers ([record and replay](#record-and-replay)) and shows the entry as it was. Until phase 6 it kept only the text and was never evaluated. ([117](part-13-presentations/117-a-world-that-keeps-itself.md), [121](part-13-presentations/121-the-tutorial-as-a-test.md))

<a id="literal"></a>
**Literal.** An object written directly in the source — `"hello"`, `#(1 2 3)`,
a quoted list — as opposed to one a program builds. Common Lisp leaves the
consequences of modifying one undefined (CLHS 3.7.1); Quokka makes source
strings and symbol names a separate heap type that refuses to be written, so
the undefined case cannot arise. ([24](part-3-compiling/24-why-compile-at-all.md))

<a id="literal-operand"></a>
**Literal operand.** An operand that *is* the value rather than directions for
finding it — the `7` in `FIX 7`. Machine-code writing usually calls this an
*immediate*, which this book avoids here because
[immediate](#immediate) already means a tagged value needing no heap object.
Two unrelated meanings, one word. ([25](part-3-compiling/25-a-machine-made-of-instructions.md))

<a id="live-region"></a>
**Live region.** A part of a web page that a screen reader reads out when it changes, marked with the attribute `aria-live`. In Quokka, what a listener form prints and its values. ([122](part-14-tables/122-events-are-objects.md))

<a id="longest-increasing-subsequence"></a>
**Longest increasing subsequence.** Of a sequence of numbers, the longest selection, kept in order but not necessarily next to each other, in which each number is larger than the one before. Redisplay uses it to decide which records stay where they are when a drawing changes order: those whose old places form such a selection are already in order, and only the others are moved. Found by *patience sorting* in *n* log *n* steps. ([121](part-13-presentations/121-the-tutorial-as-a-test.md))

<a id="lost-wake-up"></a>
**Lost wake-up.** The classic fault of waiting: a process tests whether what it waits for has happened, finds it has not, and before it can go to sleep the thing happens and its [wake-up](#wake-up) is given to nobody; then it sleeps for ever. Quokka avoids it as Java's `LockSupport.park` does, by keeping a wake-up that comes before the process parks, a [permit](#permit). ([104](part-13-presentations/104-waiting-that-parks.md))

<a id="macro"></a>
**Macro.** A function from code to code. Its [expander](#expander) is
called with the macro form, unevaluated, and the form it returns is evaluated
in place of the call — so it runs at *expansion time*, before anything else happens, and can
decide whether its arguments are evaluated at all. Macros are how a Lisp
program extends its own language without changing the [evaluator](#evaluator).
([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="macroexpand"></a>
**macroexpand.** Runs a [macro](#macro) and returns the form it produced,
without evaluating it — the first debugging tool a macro system needs, since
what a macro produces is otherwise invisible. `macroexpand-1` does one step;
`macroexpand` repeats until the head is no longer a macro. Neither descends
into subforms. ([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="macroexpansion"></a>
**Macroexpansion.** Running a [macro](#macro) to get the form it produces.
Quokka does it inside the evaluator, with a frame that remembers the caller's
[environment](#environment) so the expansion is evaluated where the call was
written. ([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="macrolet"></a>
**macrolet.** Binds a macro with a lexical scope, as `flet` binds a function.
Needed no new machinery here, because the evaluator already looked operators
up through the environment and already asked whether what it found was a
macro. Its expander runs in a null lexical environment — it cannot see the
surrounding variables, because at expansion time they do not have values yet.
([23](part-2-reading-and-running/23-more-than-one-answer.md))

<a id="margin"></a>
**Margin.** A column beside an editor's text, with a label level with the line each [stretch](#stretch) starts on. A package's text has one naming the definition each stretch is and its version, `PRICE v2`, with a dot on a stretch changed and not installed; the page moves the labels with the text as it is typed, by [position mapping](#position-mapping). ([133](part-15-environment/133-a-package-as-text.md))

<a id="marker"></a>
**Marker.** A zero-slot object, equal to nothing but itself, used as the identity of a `block` or `tagbody`. The name cannot serve, because two recursive entries to the same block must be two different targets. Markers have a header type of their own, so that nothing else can be mistaken for one. ([14](part-2-reading-and-running/14-leaving-early.md), [61](part-6-self-hosting/61-structures.md))

<a id="metaclass"></a>
**Metaclass.** The class of a class. `standard-class` is the metaclass of the classes `defclass` makes, and is an instance of itself. A program can define its own, a subclass of `standard-class`, to change how its classes behave, as the stores library's `stored-class` sees every write to its instances' slots. ([73](part-7-objects/73-classes.md), [115](part-13-presentations/115-slots-a-metaclass-can-see.md))

<a id="metaobject-protocol"></a>
**Metaobject protocol (MOP).** The design in which an object system's own parts (classes, slot definitions, generic functions, methods) are themselves objects of classes, so a program can ask them about themselves and change how they behave. Described in *The Art of the Metaobject Protocol* (1991). Its *introspective* half lets a program read these objects (`class-slots`, `generic-function-methods`), its *intercessory* half change how they work; Quokka has the first, in package `QUOKKA-MOP`. ([73](part-7-objects/73-classes.md), [78](part-7-objects/78-looking-inside-objects.md))

<a id="method"></a>
**Method.** One piece of a generic function's code, with a specializer for each required argument saying when it applies, and qualifiers such as `:before` saying how it combines with the others. ([74](part-7-objects/74-generic-functions.md))

<a id="method-combination"></a>
**Method combination.** The rule that turns a call's applicable methods into one effective method. *Standard method combination* runs the most specific primary method, which may call the next with `call-next-method`, inside any `:around` methods, between the `:before` and `:after` methods; the [operator method combinations](#operator-method-combination) and those a program defines with `define-method-combination` are the others. ([74](part-7-objects/74-generic-functions.md), [77](part-7-objects/77-method-combination.md))

<a id="method-group"></a>
**Method group.** In a long-form `define-method-combination`, a named set of a call's applicable methods, chosen by their [qualifiers](#qualifier): standard method combination's groups are the around, before, primary and after methods. The combination's body arranges the groups into an [effective method form](#effective-method-form). ([77](part-7-objects/77-method-combination.md))

<a id="mock-up"></a>
**Mock-up.** A picture of what a screen will look like at each step of a task, drawn before the thing is built, to find the questions a description leaves open. ([The environment, on paper](looking-ahead/the-environment-on-paper.md))

<a id="multiple-dispatch"></a>
**Multiple dispatch.** Choosing a method by the classes of several arguments rather than the first alone. CLOS does; Smalltalk, Java and Python dispatch on the receiver only. ([74](part-7-objects/74-generic-functions.md))

<a id="multiple-values"></a>
**Multiple values.** A form may return any number of results, and a caller
that wants one writes nothing special — the extras evaporate. Different from
returning a list, which every caller would have to take apart. `gethash`
returns the value *and* whether the key was there, which is the only way to
tell a stored nil from a missing key. ([23](part-2-reading-and-running/23-more-than-one-answer.md))

<a id="mutation"></a>
**Mutation.** In Quokka, one bounded stretch of work on the heap. No
[collection](#collection) can happen inside one, which is what makes holding a
value safe. ([4](part-1-substrate/04-rooting.md))

<a id="mutex"></a>
**Mutex.** A lock that one thread at a time can hold, short for *mutual exclusion*: a thread holds it while it changes data other threads share, and any other thread that wants it waits. Quokka's is taken with one atomic compare-and-swap, which no process switch can interrupt. ([91](part-11-processes/91-threads.md))

<a id="name-conflict"></a>
**Name conflict.** Two different symbols of one name both accessible in a [package](#package), so that the name read there would mean two things. `use-package`, `import`, `export` and `unintern` check for one before they change anything and signal a `package-error` if they would create it. ([54](part-6-self-hosting/54-packages-that-disagree.md))

<a id="nan"></a>
**NaN.** "Not a number": the IEEE 754 value for a result with no sensible answer, such as 0.0 / 0.0. *NaN boxing* is a representation trick, used by JavaScript engines, that stores every double raw in a 64-bit word and hides all other values inside the unused NaN bit patterns; Quokka [boxes](#boxing) its doubles instead. Quokka, like SBCL, signals an error rather than make a NaN or an infinity. ([48](part-6-self-hosting/48-floats.md))

<a id="nil"></a>
**nil.** The empty list, false, and the symbol named "NIL" — one value doing three jobs, which is both the convenience and the problem. A real [symbol](#symbol) in the [static area](#static-area), not an immediate; it took four chapters and four special cases to get that right. ([11](part-2-reading-and-running/11-the-trouble-with-nil.md))

<a id="non-local-exit"></a>
**Non-local exit.** Leaving a computation from the middle of it — `return-from`, `throw`. All of them are one mechanism differing only in how the target is found, and it is the same machinery a condition system needs. ([13](part-2-reading-and-running/13-the-special-operators.md))

<a id="not-applicable-a-test-result"></a>
**Not applicable (a test result).** A test that cannot say anything yet because it uses a feature that does not exist, as opposed to one that ran and got the wrong answer. Quokka's ansi-test runner reports these as *needs X*, so that a failure always means a wrong answer. pytest calls the same idea *skip*, JUnit an *assumption*. ([49](part-6-self-hosting/49-ansi-test.md))

<a id="null-environment"></a>
**Null environment.** The [lexical environment](#lexical-environment) of a form at top level, with no local variables, functions or macros around it, written `nil`. A macro's expander called with `nil` expands as if no `macrolet` were in force. ([44](part-6-self-hosting/44-the-last-three.md))

<a id="obarray"></a>
**Obarray.** The table of every [interned](#interning) symbol. The name is from "object array" and is a 1960s MIT detail that stuck. Quokka's is a list, with a hash index beside it that `intern` looks names up in, and a [root](#root) the collector must not forget. ([8](part-2-reading-and-running/08-text-becomes-structure.md))

<a id="object-capability"></a>
**Object capability.** A security model in which a program can use only the objects it holds a reference to, so that what it may do is decided by what it is given. From Mark Miller's E language. ([The environment, on paper](looking-ahead/the-environment-on-paper.md))

<a id="obsolete-instance"></a>
**Obsolete instance.** An instance whose class has been redefined with other slots since it was made, so that its slot vector is still laid out by the old wrapper. It is updated, through `update-instance-for-redefined-class`, the next time one of its slots is touched. ([76](part-7-objects/76-changing-classes.md))

<a id="opcode"></a>
**Opcode.** Short for *operation code*: the number at the start of an
instruction saying which operation it is. `CONST`, `LREF` and `JMP` are names
this book gives to opcodes so they can be read; the machine sees bytes.
([25](part-3-compiling/25-a-machine-made-of-instructions.md))

<a id="operand"></a>
**Operand.** The part of an instruction after the [opcode](#opcode), saying
what to operate on. Quokka's instructions take nought to two, and how many —
and how wide — is fixed by the opcode, which is what spares the assembler a
[branch relaxation](#branch-relaxation) pass. ([25](part-3-compiling/25-a-machine-made-of-instructions.md))

<a id="operand-stack"></a>
**Operand stack.** The pile of values that instructions push to and pop from.
`GFREF *`, `FIX 2`, `FIX 3`, `CALL 2` leaves `6` where the function and the two numbers were. Expressions
nest and a stack nests, which is why compiling to a stack machine is simpler
than compiling to anything else. In Quokka it is a vector in the heap, not a
Rust local, because of rule 4. ([25](part-3-compiling/25-a-machine-made-of-instructions.md))

<a id="operator-method-combination"></a>
**Operator method combination.** A [method combination](#method-combination) that applies one operator to the values of every applicable primary method, such as `+`, `list`, `and` or `progn`; each primary method is qualified with the combination's name. Common Lisp defines nine, and the short form of `define-method-combination` defines more. ([77](part-7-objects/77-method-combination.md))

<a id="oracle"></a>
**Oracle.** A reference implementation trusted more than your own, used to check answers against. Available only when reimplementing something that already exists, which is why compilers and databases get a testing technique original software does not. ([12](part-2-reading-and-running/12-agreeing-with-something-else.md))

<a id="output-record"></a>
**Output record.** An object in the world standing for a piece of output on the screen: a run of text, a block, an editable text, a drawing and its [shapes](#shape-record), a [presentation](#presentation). Records form a tree for each viewer, and each has a number the renderer knows it by. CLIM's term. ([94](part-12-display/94-a-screen-the-world-does-not-own.md), [96](part-12-display/96-output-records.md), [100](part-12-display/100-drawing.md), [112](part-13-presentations/112-objects-on-the-screen.md))

<a id="package"></a>
**Package.** Common Lisp's namespace for symbols: a symbol table plus rules
about which names are visible where. Before phase 2 a symbol carried only a
*home namespace*, with two possible values, because [keywords](#keyword)
cannot be represented without one; Quokka's packages are Lisp objects in the
library since then. ([8](part-2-reading-and-running/08-text-becomes-structure.md), [36](part-6-self-hosting/36-whose-symbol-is-it.md), [54](part-6-self-hosting/54-packages-that-disagree.md))

<a id="package-lock"></a>
**Package lock.** A guard that refuses changes to a package's symbols, such as defining `length` again. SBCL locks the standard packages; Quokka refuses only a person's defining form that names a `COMMON-LISP` symbol, or one external in a `QUOKKA-` package, with a `package-error` and a `continue` restart that defines it anyway. ([54](part-6-self-hosting/54-packages-that-disagree.md))

<a id="package-prefix"></a>
**Package prefix.** The `pkg:` or `pkg::` before a symbol's name, saying which package it comes from: one colon for an external symbol, two for an internal one. The printer writes one only when the reader would not find the symbol without it. ([36](part-6-self-hosting/36-whose-symbol-is-it.md), [39](part-6-self-hosting/39-printing-in-lisp.md))

<a id="package-text"></a>
**Package text.** A person's package opened as one text, the file it would be: its `defpackage`, an `in-package`, and its definitions in the package's order, each with its own comments. Installing it runs only the [stretches](#stretch) that are new or changed, removes the definitions whose stretches were taken out, and puts the package's definitions in the text's order. ([133](part-15-environment/133-a-package-as-text.md))

<a id="packed-array"></a>
**Packed array.** An array whose elements are stored without a word for each: a constant [Latin-1](#latin-1) string eight characters to a word, a [bit vector](#bit-vector) 64 bits to a word, a [byte vector](#byte-vector) eight bytes to a word, and a vector of doubles one unboxed double to a word. Each is a raw object, which the collector copies without looking inside. ([37](part-6-self-hosting/37-eight-characters-to-a-word.md), [55](part-6-self-hosting/55-arrays.md), [106](part-13-presentations/106-bytes-and-doubles.md))

<a id="parking"></a>
**Parking.** Taking a process out of the scheduler's turns until something wakes it: a process that asks the host something is parked until the answer comes, and since phase 5 one that waits for another process is parked until that process calls `%process-wake` on what it waits for. A wake-up that comes before the process parks is kept, as the *permit* of Java's `LockSupport.park` is, so it cannot be lost. ([90](part-11-processes/90-taking-turns.md), [104](part-13-presentations/104-waiting-that-parks.md))

<a id="parser"></a>
**Parser.** What the [reader](#reader) is called in most languages, where it is far larger — it must know operator precedence, statements versus expressions, declarations. A Lisp reader needs none of that, because the text is already the data structure. ([8](part-2-reading-and-running/08-text-becomes-structure.md))

<a id="patience-sorting"></a>
**Patience sorting.** A way of finding a [longest increasing subsequence](#longest-increasing-subsequence) in *n* log *n* steps, named after the card game it resembles: each number goes on the leftmost pile whose top is not smaller than it, and there are as many piles as the longest run is long. Quokka's redisplay uses it to decide which records to move. ([121](part-13-presentations/121-the-tutorial-as-a-test.md))

<a id="percent-name"></a>
**Percent name.** A name beginning with `%` — `%set-aref`, `%macro-function`
— marking something as Quokka's own rather than Common Lisp's, and not to be
written in a program. It says nothing about *what* the thing is: most are
ordinary functions, some written in Rust and some in Lisp, and a few are forms
the compiler knows. The convention stood in for a [package](#package) until
phase 2 brought one, and when every system symbol was adopted into `QUOKKA`
the prefix was kept, because it still says *implementation, not API* at a
glance. ([22](part-2-reading-and-running/22-the-percent-names.md), [36](part-6-self-hosting/36-whose-symbol-is-it.md))

<a id="permit"></a>
**Permit.** A [wake-up](#wake-up) kept for a process that was not parked when it came, so that the process's next park returns at once. The name is from Java's `LockSupport.park`; it is how Quokka avoids the [lost wake-up](#lost-wake-up). ([104](part-13-presentations/104-waiting-that-parks.md))

**Pinned entry.** A listener entry read in a package of its own, whatever package the listener is in, which leaves the listener's package as it was: how the definition editor installs a definition of package `shop` from a listener in `CL-USER`. ([131](part-15-environment/131-an-editor-for-one-definition.md))

<a id="place"></a>
**Place.** Anything `setf` can write, written as the form that reads it: a
variable, `(aref v i)`, `(gethash k h)`, a structure slot, `(getf plist :k)`.
The standard also calls it a *generalized reference*. ([43](part-6-self-hosting/43-places.md))

<a id="placeholder-and-patch"></a>
**Placeholder and patch.** How a reader returns an object that refers to itself before it is finished, as in `#1=(a . #1#)`. `#1=` records a fresh placeholder; a `#1#` read while the object is incomplete returns it; once the object is complete, a walk replaces every placeholder with the object. Also called *backpatching*. ([60](part-6-self-hosting/60-labels-and-limits.md))

<a id="plain-class"></a>
**Plain class.** A class whose instances are made only by the standard methods of `allocate-instance`, `initialize-instance` and `shared-initialize`, so that `make-instance` can make one with a [constructor](#constructor), without calling those generic functions. A program that adds a method to any of them makes the class not plain, and it goes the long way. The idea is PCL's. The word has a second sense, from chapter 115: a class whose slots no method watches through the [slot protocol](#slot-protocol), so that the slot functions reach a slot by its position. ([101](part-13-presentations/101-measured-for-being-right.md), [115](part-13-presentations/115-slots-a-metaclass-can-see.md))

<a id="position-mapping"></a>
**Position mapping.** Moving remembered places in a text through an edit so that each stays beside the same characters: a place after the replaced characters moves by the change in length, one before them stays. Text editors use it for marks, bookmarks and other people's cursors. ([133](part-15-environment/133-a-package-as-text.md))

<a id="preemption"></a>
**Preemption.** Taking the machine away from a computation that has not offered it, so that another can run. Quokka preempts a process when its slice of steps runs out, as Erlang counts reductions; a process may also give way early by yielding. ([90](part-11-processes/90-taking-turns.md))

<a id="prelude"></a>
**Prelude.** The Lisp that a Lisp system loads before any user code —
`lisp/prelude.lisp` here. Compiled into the binary with `include_str!`, since
the core VM has no filesystem, and interpreted at boot. `defun`, `when`,
`cond`, `and` and `or` live there rather than in Rust. ([16](part-2-reading-and-running/16-the-prelude.md))

<a id="present-and-accessible"></a>
**Present and accessible.** A symbol is *present* in a [package](#package) when the package's own tables hold it, and *accessible* when it is present or inherited from a package the package uses. ([54](part-6-self-hosting/54-packages-that-disagree.md))

<a id="presentation"></a>
**Presentation.** Output that remembers the object it stands for, and the type it was shown as, so that clicking it gives you the object and not just text. From the Symbolics Lisp machines and CLIM; in Quokka an [output record](#output-record) with two slots of its own. ([The environment, on paper](looking-ahead/the-environment-on-paper.md), [112](part-13-presentations/112-objects-on-the-screen.md))

<a id="presentation-method"></a>
**Presentation method.** A function chosen by a presentation type, as a method of a generic function is chosen by a class. A presentation type need not be a class, so the method is found by walking the type's supertypes by hand. `parse-input` is one. ([124](part-14-tables/124-fields.md))

<a id="presentation-type"></a>
**Presentation type.** The type a [presentation](#presentation) shows its object as, which decides which commands apply to it and what a [field](#field) accepts. In Quokka a name in a small lattice: every Common Lisp type is one, `define-presentation-type` adds one under a supertype, and a type can have [presentation methods](#presentation-method) such as `parse-input`. ([112](part-13-presentations/112-objects-on-the-screen.md), [124](part-14-tables/124-fields.md))

<a id="presentation-to-command-translator"></a>
**Presentation-to-command translator.** CLIM's rule that turns a press on a [presentation](#presentation) into a command with its object as an argument. In Quokka, a right press on an object lists the commands defined on its type and the commands of a viewer whose second parameter takes it. ([125](part-14-tables/125-commands-that-take-more.md))

<a id="pretty-printer"></a>
**Pretty printer.** The part of a Common Lisp printer that lays a long form out over several lines with indentation, controlled by `*print-pretty*`, `*print-right-margin*` and their kin. Tier 2 in Quokka: the variables exist and are not yet consulted. ([52](part-6-self-hosting/52-printing-for-another-lisp.md))

<a id="prevalence"></a>
**Prevalence.** Keeping a system's data as live objects in memory rather than in a separate database, and making it survive a restart with snapshots and a journal of every change since the last one, replayed on start. Also called *system prevalence*; named by the Prevayler project, and Common Lisp has `bknr.datastore`. A Quokka world in the browser keeps itself this way: its image is the [snapshot](#snapshot), and the listener journal and the data journal of its stores, folded in by [checkpoints](#checkpoint), hold the rest. ([116](part-13-presentations/116-a-store-that-remembers.md), [117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="primary-value"></a>
**Primary value.** The first of a form's [multiple values](#multiple-values), or `NIL` when it has none: what a caller that wants one value receives (CLHS glossary). Quokka's differential tests compare primary values with SBCL's. ([40](part-6-self-hosting/40-the-loop-closes.md))

<a id="primitive"></a>
**Primitive.** An operation the [VM](#vm) provides directly in Rust rather than
in Lisp: arithmetic, allocation, input and output. The *primitive table* is the
only door between the two languages. ([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md), [22](part-2-reading-and-running/22-the-percent-names.md))

<a id="print-object"></a>
**`print-object`.** The generic function a program specialises to say how its objects print. Quokka's printer calls it for instances, structures and conditions, and for any other object only once a program has defined a method on a built-in class; its method on `t` is the printer's own code. ([75](part-7-objects/75-printing-objects.md))

<a id="print-read-consistency"></a>
**Print-read consistency.** The printer's contract in Common Lisp: what `prin1` writes, `read` reads back as the same object (or an equal one, for a list). For symbols it means a package prefix when the current package would not find the symbol alone, and `|...|` around a name the reader would change. ([39](part-6-self-hosting/39-printing-in-lisp.md))

<a id="printer"></a>
**Printer.** Turns heap objects back into text. The *P* in [REPL](#repl), and how a [reader](#reader) is tested: text that survives read-then-print was almost certainly read correctly. ([8](part-2-reading-and-running/08-text-becomes-structure.md))

<a id="printing-readably"></a>
**Printing readably.** Printing with `*print-readably*` true: the printer must write each object so that `read` gives back an equal one, or signal a `print-not-readable` error. A package, a stream or a function cannot be printed readably. `with-standard-io-syntax` turns it on, along with every other printer and reader variable's standard value. ([52](part-6-self-hosting/52-printing-for-another-lisp.md))

<a id="proactor"></a>
**Proactor.** A design for input and output in which a program hands requests to the system and later collects the finished answers, instead of waiting for each. Quokka's [host requests](#host) have this shape; see [completion queue](#completion-queue). ([31](part-5-the-image/31-asking-the-outside-world.md))

<a id="process"></a>
**Process.** One of several computations running in the same world, taking turns on one machine: a saved set of the machine's registers, its own stack, and its own [bindings vector](#bindings-vector) for the special variables it binds. A switch between processes saves one set of registers and loads another, and walks no bindings. Quokka's are [green threads](#green-thread), as Genera's and Smalltalk's are, scheduled by the machine itself; a program sees them as threads. ([90](part-11-processes/90-taking-turns.md), [91](part-11-processes/91-threads.md), [105](part-13-presentations/105-a-value-cell-for-each-process.md))

<a id="proclamation"></a>
**Proclamation.** A declaration that holds everywhere rather than in one scope. `defvar` *proclaims* a variable special, and it must do so before any code that binds the variable is compiled, because the compiler decides at compile time whether a binding is lexical or dynamic. ([40](part-6-self-hosting/40-the-loop-closes.md))

<a id="progn"></a>
**progn.** Evaluates several forms in order and yields the last. It lets a sequence stand where one form is expected; the bodies of `lambda` and `defun` are implicit `progn`s. ([10](part-2-reading-and-running/10-functions-and-scope.md))

<a id="program-counter-pc"></a>
**Program counter (`Pc`).** The offset of the next instruction. Keeping it in
a heap register rather than a Rust local is what lets the VM stop between
instructions and resume later — and what lets an image be saved mid-run.
([25](part-3-compiling/25-a-machine-made-of-instructions.md))

<a id="promise"></a>
**Promise.** In a browser, an object standing for an answer that has not
arrived yet. JavaScript that asks for something slow gets a Promise back at
once and finishes; when the answer comes, the browser runs a callback with it.
The reason a browser host cannot answer a [host request](#host) on the spot.
([31](part-5-the-image/31-asking-the-outside-world.md))

<a id="proper-name"></a>
**Proper name.** A class's name when it is also what `find-class` finds for that name (CLHS 4.3.1). `(setf class-name)` can take it away, and then a `defclass` of the name makes a new class instead of redefining the old one. ([78](part-7-objects/78-looking-inside-objects.md))

<a id="proper-dotted-and-circular-list"></a>
**Proper, dotted and circular list.** The three shapes a chain of conses can have. A *proper* list ends in `nil`, `(a b c)`; a *dotted* list ends in another atom, `(a b . c)`; a *circular* list does not end, because some cons's [cdr](#cdr) points back at an earlier cons. CLHS says for each list function which shapes it accepts. ([67](part-6-self-hosting/67-list-gaps.md))

<a id="property-list-plist"></a>
**Property list (plist).** A list of alternating keys and values,
`(:colour red :size 3)`, read with `getf`. Adding a key puts it on the front,
which makes a new list — why `(setf (getf …))` must write the place that holds
the list as well. ([43](part-6-self-hosting/43-places.md)) ([51](part-6-self-hosting/51-symbol-cells.md))

<a id="qualifier"></a>
**Qualifier.** A word written in a `defmethod` between the name and the parameters, such as `:before` in `(defmethod draw :before ((s shape)) ...)`, saying what part the method plays in [method combination](#method-combination). A method with none is a primary method. ([74](part-7-objects/74-generic-functions.md), [77](part-7-objects/77-method-combination.md))

<a id="quasiquotation"></a>
**Quasiquotation.** Another name for [backquote](#backquote), after the logician Quine's corner quotes, which mark a template with holes in it. ([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="quicklisp"></a>
**Quicklisp.** Common Lisp's library manager: an index of a few thousand
libraries and a downloader, so `(ql:quickload "mito")` fetches a library and
its dependencies and loads them into the Lisp you are running. Each release is
a *curated snapshot* — versions known to build together — which is the choice
that made it trusted. It builds on ASDF (Another System Definition Facility),
the build system that compiles and loads a set of files in dependency order.
Quokka has no equivalent and will eventually need one. ([Further reading](further-reading.md))

<a id="quote"></a>
**Quote.** `'x` reads as the list `(quote x)` — ordinary structure, not syntax. The evaluator later treats `quote` as "give me this rather than running it", which is how a program says *data* rather than *code*. ([8](part-2-reading-and-running/08-text-becomes-structure.md))

<a id="race"></a>
**Race.** Two things happening at once whose result depends on which finishes first. Quokka's page met one when the world's answer to a key replaced an editor's whole text and wiped out what had been typed in the meantime; the world now sends a change to a range instead. A generic function's cache met another, between a thread computing an effective method and a `defmethod` in another thread. ([74](part-7-objects/74-generic-functions.md), [119](part-13-presentations/119-help-while-you-type.md))

<a id="random-state"></a>
**Random state.** The state of a pseudorandom number generator: `random` draws from one and advances it, so two copies of a state give the same numbers. Quokka's generator is xoshiro128**, four 32-bit words; a world starts with the same `*random-state*` each time, and `(make-random-state t)` seeds a fresh one from the host's clock. ([108](part-13-presentations/108-a-beginners-first-pages.md))

<a id="ratchet-in-testing"></a>
**Ratchet (in testing).** A baseline that may only improve: the list of tests that pass is committed, and a change that makes one of them fail is refused, while a change that makes more pass updates the list. Quokka's ansi-test run is one. ([49](part-6-self-hosting/49-ansi-test.md))

<a id="ratio"></a>
**Ratio.** An exact quotient of two integers, such as `1/3`, kept as a numerator and a denominator in lowest terms with a positive denominator, so that one number has one representation. With the integers they are the *rationals*. ([70](part-6-self-hosting/70-ratios.md))

<a id="rational-canonicalisation"></a>
**Rational canonicalisation.** The rule that a rational is always in its one standard form: a ratio in lowest terms with a denominator above 1, and an integer whenever the denominator would be 1, so `(/ 4 2)` is the integer 2. (CLHS 12.1.3.2; [70](part-6-self-hosting/70-ratios.md))

<a id="raw-slots"></a>
**Raw slots.** An object whose words are *not* references — a string's
character codes, a bignum's digits — and which the collector must copy rather
than follow. Quokka draws the line at type number 64: below it slots are
traced, at or above they are raw. A type on the wrong side corrupts the heap
silently, so a test guards it. ([19](part-2-reading-and-running/19-things-with-an-index.md))

<a id="re-entrant"></a>
**Re-entrant.** Safe to call again while a call is still in progress. Quokka's `compile-form` keeps its work in global variables, so it became re-entrant by saving and restoring them around each call. That is not the same as safe for two processes at once, whose calls interleave rather than nest. ([40](part-6-self-hosting/40-the-loop-closes.md))

<a id="reachable"></a>
**Reachable.** Able to be found by following references from a [root](#root).
This is the definition of "still wanted" that garbage collection uses.
([3](part-1-substrate/03-what-is-alive.md))

<a id="reader"></a>
**Reader.** The part of a runtime that turns text into structure. In Lisp it is
unusually small, because the structure it produces is ordinary lists.
([Preface](what-has-to-be-built.md))

<a id="reader-conditional"></a>
**Reader conditional.** `#+name form` and `#-name form`: the reader keeps FORM only when NAME is (or is not) among the Lisp's `*features*`, so one file can say different things to different Lisps. ([78](part-7-objects/78-looking-inside-objects.md))

<a id="reader-macro"></a>
**Reader macro.** A function the [readtable](#readtable) holds for a character, called by the reader when it meets that character, which expands syntax into ordinary code before the evaluator sees it: `'x` becomes `(quote x)`, and [backquote](#backquote) is the one that earns its keep. `(`, `'`, `"` and `;` are all reader macros in Common Lisp; a comment is one that returns no value at all. A *dispatching* macro character, such as `#`, reads one more character and looks that one up in a second table. ([15](part-2-reading-and-running/15-code-that-writes-code.md), [38](part-6-self-hosting/38-reading-in-lisp.md))

<a id="readtable"></a>
**Readtable.** The table that tells Common Lisp's [reader](#reader) what each character means: whitespace, part of a [token](#token), or a [reader macro](#reader-macro). `*readtable*` is the current one, and a program changes syntax by changing a copy. ([38](part-6-self-hosting/38-reading-in-lisp.md))

<a id="readtable-case"></a>
**Readtable case.** A setting of the [readtable](#readtable) saying what the reader does to the unescaped letters of a [token](#token): `:upcase` (the standard) raises them, `:downcase` lowers them, `:preserve` leaves them, and `:invert` flips a token whose letters are all one case. The printer follows it, so that what it writes reads back. ([58](part-6-self-hosting/58-the-readers-last-gaps.md))

<a id="reconciliation"></a>
**Reconciliation.** Comparing a viewer's fresh drawing with the one on the page, record by record, so that only what changed is sent. A record that says what it is, such as a presentation of an object, is paired with the old record that says the same, wherever it moved; any other record with an old one of its class, in order. The fresh record is kept and takes the old one's number. React made the technique familiar for its "virtual DOM". ([96](part-12-display/96-output-records.md), [111](part-13-presentations/111-which-record-survives.md), [121](part-13-presentations/121-the-tutorial-as-a-test.md))

<a id="record-and-replay"></a>
**Record and replay.** Making a computation repeatable by recording everything it received from outside, and on replay giving it the recorded answers instead of asking again. Deterministic replay debuggers such as rr work this way; a Quokka world can, because a host request is its only way out, and it records the clock, lines read and files loaded for each listener form. ([117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="recursive-lock"></a>
**Recursive lock.** A [mutex](#mutex) that the thread holding it may take again, and that is released only when every taking has been given back. Quokka's `with-recursive-lock` is one, as in bordeaux-threads. ([102](part-13-presentations/102-when-something-goes-wrong.md))

<a id="register-machine"></a>
**Register machine.** An instruction set whose instructions name where their
operands are — `ADD r3, r1, r2` — like real hardware. Fewer, larger
instructions than a [stack machine](#stack-machine), and a harder compiler,
because something must decide which value lives in which register. ([24](part-3-compiling/24-why-compile-at-all.md))

<a id="redo-record"></a>
**Redo record.** A note written before a change of several steps, saying what the change is, so that a crash part way through is finished from the note at the next start. One write makes the note true or not, and every step after it can be done twice without harm. Databases keep them in their logs; a Quokka page writes one in a world's `meta.json` before it restores a [save point](#save-point). ([138](part-15-environment/138-commits-and-save-points.md))

<a id="renderer"></a>
**Renderer.** The small program in the page that turns display messages into what the browser shows, and the person's actions into events. It draws what it is told and decides nothing. ([94](part-12-display/94-a-screen-the-world-does-not-own.md))

<a id="repl"></a>
**REPL.** Read, Eval, Print, Loop — a prompt that reads what you type, runs it,
prints the answer and comes back for more. Invented for Lisp in 1964; now in
every language. ([Preface](what-has-to-be-built.md))

<a id="report"></a>
**Report (of a condition).** What a condition prints as for a person to read: what `princ` and `~A` show, and a host shows for an error nobody handled. `define-condition`'s `:report` option gives it, as a string or a function of the condition and a stream; a condition type without one reports as its parent does. ([79](part-8-conditions/79-conditions-are-objects.md))

<a id="reserve-heap"></a>
**Reserve (heap).** An eighth more room that the machine grants itself, once, when an allocation passes the heap's limit, so that the `storage-condition` it then signals has room for a handler or the debugger to run. A collection takes the reserve back as soon as what is alive and the reserve together fit under the old limit. ([20](part-2-reading-and-running/20-errors-you-can-catch.md))

<a id="restart"></a>
**Restart.** A way of carrying on from an error that the code signalling it offers, chosen by a handler or by the person at the keyboard: `ccase`'s `store-value` stores a new value and tries again. `restart-case` establishes restarts for the extent of a form, and `invoke-restart` takes one. ([56](part-6-self-hosting/56-small-functions.md), [82](part-8-conditions/82-restarts.md), [141](part-15-environment/141-the-debugger-in-a-tile.md))

<a id="retrying-a-frame"></a>
**Retrying a frame.** Leaving everything a [call frame](#call-frame) started, with its cleanups run and its special bindings undone, and making its call again in the same place, so that the caller receives the new call's values. With a function redefined in between, it is how a fix takes effect without starting the program again. Quokka's `restart-frame` calls the current definition of the frame's function's name. ([87](part-10-frames/87-retrying-a-frame.md))

<a id="role"></a>
**Role.** A word with two meanings in this book. In a [theme](#theme), a role is the look of a named property, such as the listener's notes, which the page turns into a style for every record that names the property ([113](part-13-presentations/113-colours-a-program-can-name.md)). In [WAI-ARIA](#wai-aria), a role is what a part of a page is, such as a region, a menu or a list box, told to a screen reader ([122](part-14-tables/122-events-are-objects.md)).

<a id="rolling-back"></a>
**Rolling back.** Putting a system's definitions back as a [commit](#commit) has them: each changed one replaced by the committed version, each made since removed, and its data left as it is. Variables are kept, since they hold data. Nothing is lost, since every definition replaced stays as a version. ([138](part-15-environment/138-commits-and-save-points.md))

<a id="root"></a>
**Root.** A location holding a value that is *not* inside the heap — a machine
register, a global table, a local variable in the implementation language.
Garbage collection starts its search from these. A root is a *place*; a
[value](#value) is a *thing*.
([3](part-1-substrate/03-what-is-alive.md))

<a id="rooting"></a>
**Rooting.** Telling the collector about a location it cannot find by itself.
([4](part-1-substrate/04-rooting.md))

<a id="row-major-order"></a>
**Row-major order.** Laying a grid out as a line, one row after another: element (i, j) of an array with three columns is element 3i + j of the line. How an array of several dimensions keeps its elements, and what `row-major-aref` indexes. ([55](part-6-self-hosting/55-arrays.md))

<a id="s-expression"></a>
**S-expression.** "Symbolic expression": Lisp's single notation, used for both
code and data. `(* 6 7)` is a list of three things, not special syntax.
([Preface](what-has-to-be-built.md))

<a id="safe-for-space"></a>
**Safe for space.** Said of a language implementation that keeps alive only what a program can still use. A closure that holds its whole scope, as Quokka's linked environments do, keeps every variable of that scope alive whether or not the closure uses it, and so is not safe for space; a flat closure, which copies only what it uses, is. Shao and Appel, "Space-efficient closure representations" (1994). ([24](part-3-compiling/24-why-compile-at-all.md), [108](part-13-presentations/108-a-beginners-first-pages.md))

<a id="safepoint"></a>
**Safepoint.** A point in a program where the garbage collector may run, and where nothing may therefore hold an unprotected reference into the heap. In Quokka it is the end of a [mutation](#mutation): the collector runs only between mutations, and Rust's types make a value impossible to keep across one. ([4](part-1-substrate/04-rooting.md))

<a id="sampling-profiler"></a>
**Sampling profiler.** A tool that stops a running program many times a second and records which function it was in, so that the functions where the time goes have the most samples. We used macOS's `sample` on the machine itself; Lisp code is measured in [steps](#step) instead. ([114](part-13-presentations/114-where-the-time-went.md), [120](part-13-presentations/120-the-second-look.md))

<a id="save-point"></a>
**Save point.** A snapshot of a whole world, data included, kept under a name until it is removed, and restored to bring the whole world back as it was. Kept apart from [commits](#commit), which roll back definitions only. A browser page keeps them beside the world's snapshots, and a restore is finished through a [redo record](#redo-record) if the tab dies during it. ([The environment, on paper](looking-ahead/the-environment-on-paper.md), [138](part-15-environment/138-commits-and-save-points.md))

<a id="sbcl"></a>
**SBCL.** Steel Bank Common Lisp, a mature Common Lisp implementation, and Quokka's [oracle](#oracle). A reference to check answers against, never something Quokka needs in order to build. ([12](part-2-reading-and-running/12-agreeing-with-something-else.md))

<a id="self-hosting"></a>
**Self-hosting.** When a compiler can compile its own source, so the system needs nothing outside it to rebuild. The point at which Quokka's Rust stops growing and every further feature is written in Lisp. ([The bootstrap](the-bootstrap.md))

<a id="semispace"></a>
**Semispace.** One of the two halves a [copying collector](#copying-collector)
works between. At any moment one holds everything and the other is empty.
([6](part-1-substrate/06-cheneys-algorithm.md))

<a id="separate-chaining"></a>
**Separate chaining.** The textbook way to build a hash table: a vector of short lists, one per hash value, so that finding a key costs a hash and a few comparisons in one list. Quokka's symbol index is built this way. ([8](part-2-reading-and-running/08-text-becomes-structure.md), [59](part-6-self-hosting/59-hash-tables-finished.md))

<a id="sequence"></a>
**Sequence.** Common Lisp's name for anything `length` and `elt` work on:
lists, vectors and strings. The functions over them dispatch on which kind
they were given. ([19](part-2-reading-and-running/19-things-with-an-index.md))

<a id="setf"></a>
**setf.** The general way to write a place in Common Lisp: `(setf (aref v i)
x)`, `(setf (gethash k h) v)`, `(setf x 1)`. A macro that turns a *reader* —
`aref`, `gethash` — into the corresponding writer, so a program names what it
wants to change in the same words it would use to read it. Tier 0's knows a
fixed list of places; the tier-1 library's can be taught new ones, and expands
a place tier 0 knows exactly as tier 0 did. ([19](part-2-reading-and-running/19-things-with-an-index.md), [43](part-6-self-hosting/43-places.md))

<a id="setf-expander"></a>
**setf expander.** How `setf` is taught a place it has never seen. Tier 0's
is a table from a reader's name to a writer's name, which is what `defstruct`
needs and what `defsetf`'s short form still is. `define-setf-expander` is the
general kind: a function from the place's subforms to its five-value
[setf expansion](#setf-expansion), so that a place inside a place, such as
`(getf plist :k)`, can be written. ([21](part-2-reading-and-running/21-records.md), [43](part-6-self-hosting/43-places.md))

<a id="setf-expansion"></a>
**setf expansion.** The five values `get-setf-expansion` returns for a
[place](#place): temporaries, the subforms they hold, store variables, a form
that writes and a form that reads. A macro that reads *and* writes a place —
`incf`, `push` — binds the temporaries once and uses both forms, so each
subform is evaluated exactly once, left to right. ([43](part-6-self-hosting/43-places.md))

<a id="setf-function"></a>
**Setf function.** A function named by a list, `(setf name)`, which `setf` calls to write a place `(name ...)`, with the new value as its first argument: `(defun (setf box-value) (new box) (setf (car box) new))` makes `(setf (box-value b) 3)` work. Quokka keeps it as CLISP does, in the function cell of an uninterned symbol hung on NAME's [property list](#property-list-plist). ([66](part-6-self-hosting/66-setf-functions.md))

<a id="shadowing-symbol"></a>
**Shadowing symbol.** A symbol a [package](#package) has declared will win any [name conflict](#name-conflict) over its name, made with `shadow` or `shadowing-import`. It hides the inherited symbols of the same name. ([54](part-6-self-hosting/54-packages-that-disagree.md))

<a id="shallow-binding"></a>
**Shallow binding.** One way to implement [special variables](#special-variable): the current value lives in the symbol, binding saves the old value and stores the new one, and ending the binding puts the old one back. Reading is one load; switching threads has to swap bindings. Its alternative, *deep binding*, keeps bindings in a per-thread list that every read searches. Quokka used shallow binding until phase 5, and now keeps the global value in the symbol and each process's bindings in [thread-local storage](#thread-local-storage) of its own. ([34](part-6-self-hosting/34-standing-on-its-own.md), [105](part-13-presentations/105-a-value-cell-for-each-process.md))

<a id="shape-record"></a>
**Shape record.** An [output record](#output-record) for one shape in a drawing, such as a rectangle, an ellipse, a line or a piece of text, made by a `draw-` function inside `with-drawing`, with the shape's kind, coordinates and [ink](#ink) as its properties. The page draws each as one SVG element. ([100](part-12-display/100-drawing.md))

<a id="shared-structure"></a>
**Shared structure.** Parts of a data structure reached by more than one path, such as one list that is two elements of another, or a list whose last cons points back at its first (a *circular* list). With `*print-circle*` true the printer labels such a part `#1=` where it first appears and writes `#1#` for it afterwards, and the reader rebuilds the sharing from the labels. ([52](part-6-self-hosting/52-printing-for-another-lisp.md))

<a id="shortest-round-trip-printing"></a>
**Shortest round-trip printing.** Printing a float as the fewest decimal digits that read back as exactly the same float: `0.1`, though the double nearest 0.1 is 0.1000000000000000055511151231257827.... Solved by Steele and White (1990); made fast by Grisu (2010) and Ryu (2018). The reverse problem, reading a decimal into the nearest float, is Clinger's (1990). ([48](part-6-self-hosting/48-floats.md))

<a id="signal"></a>
**Signal.** To offer a [condition](#condition) to the active handlers, innermost first. A handler may take it, with a non-local exit, or decline; `signal` returns nil if none took it, and `error` stops the program. ([80](part-8-conditions/80-handlers-that-do-not-unwind.md))

<a id="significand"></a>
**Significand.** The digits of a [float](#float-floating-point-number), as a whole number, before the power of two scales them; also called the *mantissa*. `integer-decode-float` returns it with the exponent and the sign. ([48](part-6-self-hosting/48-floats.md))

<a id="simple-array"></a>
**Simple array.** An array with one dimension and nothing else to it: no fill pointer, not adjustable, not displaced. In Quokka a general vector, a string or a [bit vector](#bit-vector), each the object it always was; every other array is an [array header](#array-header). ([55](part-6-self-hosting/55-arrays.md))

<a id="simple-vector"></a>
**Simple vector.** A fixed-length run of slots holding any values, indexed
by [aref](#aref): an array of one dimension and element type `t`, with no fill pointer, not adjustable and not displaced. Until chapter 55 it was the only kind of array Quokka had; it is now one of several [simple arrays](#simple-array). ([19](part-2-reading-and-running/19-things-with-an-index.md), [55](part-6-self-hosting/55-arrays.md))

<a id="slice"></a>
**Slice.** A bounded stretch of execution after which the VM returns control to
whoever called it, so a browser can repaint and respond. The caller says how
many steps. ([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md))

<a id="slime"></a>
**SLIME.** Superior Lisp Interaction Mode for Emacs: the usual way to develop
Common Lisp, where the editor is one program and Lisp is another, and the two
talk over a socket using a protocol called Swank. Its feature list — evaluate
the form at point, jump to a definition, show arguments while you type — is a
good specification for Quokka's own environment. Its architecture is the one
Quokka does not have, because the editor will live inside the image. ([Further reading](further-reading.md))

<a id="slot-of-a-layout"></a>
**Slot (of a layout).** A named place on the screen that a program opens [viewers](#viewer) into, such as the Rolodex's `:detail`, described with the others by `define-layout`. A slot always holds a viewer: the one opened into it, or one that says *Nothing open*. Not to be confused with a slot of a CLOS object. ([126](part-14-tables/126-slots.md))

<a id="slot-definition"></a>
**Slot definition.** An object describing one slot of a class: its name, its [initargs](#initarg), its [initform](#initform), its readers and writers. Slot definitions are instances of classes too, and `class-slots` returns them. ([73](part-7-objects/73-classes.md), [78](part-7-objects/78-looking-inside-objects.md))

<a id="slot-protocol"></a>
**Slot protocol.** The four generic functions that every slot access goes through in the metaobject protocol: `slot-value-using-class`, its `setf`, `slot-boundp-using-class` and `slot-makunbound-using-class`. A method on one, specialised on a [metaclass](#metaclass), sees every read or write of a slot of that metaclass's instances; the stores library uses one to see writes. Quokka passes the generic functions by for a [plain class](#plain-class). ([115](part-13-presentations/115-slots-a-metaclass-can-see.md))

<a id="slot-vector"></a>
**Slot vector.** The vector a [standard instance](#standard-instance) keeps its slots' values in, in the order its [wrapper](#wrapper) lists their names. It is kept apart from the instance so that a redefined class can give an instance a new one while the instance stays the same object. ([73](part-7-objects/73-classes.md), [76](part-7-objects/76-changing-classes.md))

<a id="snapshot"></a>
**Snapshot.** A copy of a whole world at one moment, as an [image](#image). The browser page keeps each world as its last snapshot and the [journals](#journal) written since, and a [checkpoint](#checkpoint) replaces the snapshot with a newer one. ([117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="source-transformation"></a>
**Source transformation.** Rewriting a program into a simpler one that means the same, before it runs. A [macro](#macro) is one; Quokka also rewrites a full [lambda list](#lambda-list) into a simple list and a `let*` this way. ([18](part-2-reading-and-running/18-lambda-lists.md))

<a id="special-operator"></a>
**Special operator.** A form that decides for itself whether, when, or in what environment its arguments are evaluated — or whose arguments are not expressions at all. `if` must be one, or both branches would run before it could choose. Common Lisp has exactly 25, they are a *basis* rather than a feature list, and everything else is macros over them. ([9](part-2-reading-and-running/09-what-a-form-means.md), [13](part-2-reading-and-running/13-the-special-operators.md))

<a id="special-variable"></a>
**Special variable.** A variable whose binding is visible to everything *called* while the binding is in force, not only to the code written inside it — what other languages call dynamic scope. Common Lisp names them with asterisks, like `*package*`, and makes them with `defvar` and `defparameter`. ([34](part-6-self-hosting/34-standing-on-its-own.md))

<a id="specializer"></a>
**Specializer.** What a method's parameter says an argument must be for the method to apply: a class, as in `((s circle))`, or one particular object, as in `((n (eql 7)))`. ([74](part-7-objects/74-generic-functions.md))

<a id="stack-machine"></a>
**Stack machine.** An instruction set whose instructions take no operands and
work on an implicit stack: `CONST 3`, `CONST 4`, `ADD`. Tiny instructions and a
simple compiler, at the cost of more of them. What Quokka's bytecode is,
chosen for size rather than speed. ([24](part-3-compiling/24-why-compile-at-all.md), [25](part-3-compiling/25-a-machine-made-of-instructions.md))

<a id="stack-pointer"></a>
**Stack pointer.** How deep the [operand stack](#operand-stack) currently is.
Popped slots are cleared, because every slot of a traced object is traced and
a dead one would keep what it last held alive. ([25](part-3-compiling/25-a-machine-made-of-instructions.md))

<a id="stale-definition"></a>
**Stale (definition).** A definition whose compiled code is older than what its form now means, because a macro it expanded, or a name it called that has since become a macro, was defined after it was compiled. The world marks it, and recompiles it from its kept form when asked. ([85](part-9-definitions/85-who-uses-what.md))

<a id="standard-instance"></a>
**Standard instance.** The heap object for an instance of a class `defclass` made: a [wrapper](#wrapper) and a [slot vector](#slot-vector). It has a heap type of its own, which with the [funcallable instance](#funcallable-instance) is the part of CLOS that is Rust. ([73](part-7-objects/73-classes.md))

<a id="static-area"></a>
**Static area.** The first words of the heap, which the collector copies verbatim and never relocates. A reference into it is therefore a compile-time constant, which is how `nil` can be an ordinary symbol *and* `Value::NIL` a Rust constant. `t` lives there too, and so does the unsupplied marker of [lambda lists](#lambda-list), a symbol kept there so that no name reaches it (#248). We once expected the keyword package to live there too; it is an ordinary object, as every package is. ([11](part-2-reading-and-running/11-the-trouble-with-nil.md))

<a id="static-space"></a>
**Static space.** SBCL's name for a region of memory the collector never moves, where `NIL` lives. Quokka's is the [static area](#static-area). ([11](part-2-reading-and-running/11-the-trouble-with-nil.md))

<a id="step"></a>
**Step.** One instruction of Quokka's machine (in the cold build's interpreter, one move of the evaluator), the unit in which a [slice](#slice) is measured. A count of steps is the same on every computer, so it can be written into a test where a time cannot. ([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md), [25](part-3-compiling/25-a-machine-made-of-instructions.md), [101](part-13-presentations/101-measured-for-being-right.md))

<a id="step-allowance"></a>
**Step allowance.** A number of its own steps that a [process](#process) may run before the machine ends it, as `terminate-thread` would. Only the process's own steps count, so it is given up at the same point on every machine, however the host [slices](#slice) the run. A world replaying its journal gives one to each form, so that a form that does not end cannot keep the world from opening. ([117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="step-benchmark"></a>
**Step benchmark.** A list of common forms, each with the number of machine steps it costs, kept in `tests/steps/`. A test runs every form and fails if one costs more than the list says, so a change that makes something slower has to say so; a change that makes a form cheaper writes the new number in. A [ratchet](#ratchet-in-testing) for speed. ([101](part-13-presentations/101-measured-for-being-right.md), [103](part-13-presentations/103-a-tutorial-for-every-gate.md))

<a id="step-budget"></a>
**Step budget.** The number of [steps](#step) a host lets a computation run before control comes back: for one slice, so that the browser can draw a frame, and for one form at the terminal, so that a form that never ends is stopped. The machine counts them and never tells Lisp how many are left. ([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md), [49](part-6-self-hosting/49-ansi-test.md))

<a id="sticky-bit"></a>
**Sticky bit.** In rounding, one bit that records whether anything was left over beyond the digits kept, so that a value just above a halfway point is not rounded as if it were exactly halfway. Quokka's conversion of a ratio to a double keeps one. ([70](part-6-self-hosting/70-ratios.md))

<a id="store"></a>
**Store.** In Quokka's stores library, a collection of objects that knows how to keep them safe. A *journalled* store takes only instances of a `stored-class`, makes every change in a [transaction](#transaction), and writes each finished transaction to the world's data [journal](#journal), so that a reload gives every change back; it can also undo its last transactions. ([116](part-13-presentations/116-a-store-that-remembers.md), [127](part-14-tables/127-undo.md))

<a id="stream"></a>
**Stream.** An object that hands out characters one at a time (an *input* stream) or accepts them (an *output* stream), remembering where it is. Quokka has string streams of both kinds, the console's streams, file streams on the [image host](#image-host), and [Gray streams](#gray-stream) that a program defines, which is how output reaches a viewer. ([38](part-6-self-hosting/38-reading-in-lisp.md), [39](part-6-self-hosting/39-printing-in-lisp.md), [88](part-10-frames/88-reading-the-console.md), [95](part-12-display/95-streams-a-program-defines.md), [128](part-14-tables/128-files.md))

<a id="stretch"></a>
**Stretch.** One top-level form of a [package text](#package-text) with the comments that belong to it: the unit its [margin](#margin) labels and its install compares with the world's definitions. ([133](part-15-environment/133-a-package-as-text.md))

<a id="string"></a>
**String.** A heap object whose slots hold character codes rather than
[values](#value), which is why it sits on the raw side of the collector's line
(see [raw slots](#raw-slots)). Common Lisp counts it as a vector, so `length`
and [aref](#aref) work on one. A writable string holds one character per word;
a constant one whose characters are all [Latin-1](#latin-1) holds eight. ([8](part-2-reading-and-running/08-text-becomes-structure.md), [19](part-2-reading-and-running/19-things-with-an-index.md), [37](part-6-self-hosting/37-eight-characters-to-a-word.md))

<a id="style-warning"></a>
**Style warning.** A warning about something that is allowed but probably not meant, such as a call of a function nobody has defined yet: the function may be defined later in the same file. Common Lisp's type for it is `style-warning`, a kind of `warning`, and a compiler prints it without treating the code as wrong. ([85](part-9-definitions/85-who-uses-what.md), [103](part-13-presentations/103-a-tutorial-for-every-gate.md))

<a id="subnormal"></a>
**Subnormal.** A float too small for the normal range, which gives up leading bits of its [significand](#significand) to reach closer to zero. The smallest double, about 4.9 × 10^-324, has one significant bit. IEEE 754 calls producing one *underflow*. ([48](part-6-self-hosting/48-floats.md))

<a id="supplied-p-parameter"></a>
**Supplied-p parameter.** The third element of an `&optional` or `&key` entry,
bound to true when an argument was actually given. It exists because `nil` is
a perfectly good argument, so "absent" and "nil" have to be different things.
([18](part-2-reading-and-running/18-lambda-lists.md))

<a id="symbol"></a>
**Symbol.** A named thing: `car`, `+`, `my-variable`. Lisp symbols are objects in their own right, not just text. A Quokka symbol has seven slots: its name, its global value (its [value cell](#value-cell)), its function, its [property list](#property-list-plist), whether it names a special operator, its home [package](#package), and the index of its cell in every process's [bindings vector](#bindings-vector). ([8](part-2-reading-and-running/08-text-becomes-structure.md), [36](part-6-self-hosting/36-whose-symbol-is-it.md), [51](part-6-self-hosting/51-symbol-cells.md), [105](part-13-presentations/105-a-value-cell-for-each-process.md))

<a id="symbol-macro"></a>
**Symbol macro.** A symbol that stands for a form within a region of code,
made by `symbol-macrolet`: reading it reads the form, `setq` of it is `setf`
of the form, and a variable binding of the same name inside the region
shadows it. `define-symbol-macro` makes a global one, which any lexical binding of the name hides. ([44](part-6-self-hosting/44-the-last-three.md), [56](part-6-self-hosting/56-small-functions.md))

<a id="synchronous-and-asynchronous"></a>
**Synchronous and asynchronous.** A *synchronous* call waits until its answer comes back; an *asynchronous* one hands over a request and carries on, and the answer arrives later. A browser allows only asynchronous input and output, so every Quokka [host request](#host) is asynchronous. ([31](part-5-the-image/31-asking-the-outside-world.md))

<a id="syntax-type"></a>
**Syntax type.** What a character is to the reader: whitespace, a *constituent* (an ordinary character of a [token](#token)), a single escape `\`, a multiple escape `|`, or a [reader macro](#reader-macro) character. `set-syntax-from-char` gives one character another's type. ([58](part-6-self-hosting/58-the-readers-last-gaps.md))

<a id="system-asdf"></a>
**System.** A named group of packages that load and travel together, from ASDF's `defsystem` in Common Lisp practice. Common Lisp has no sub-packages, so a system is how related packages are kept together. In Quokka, `define-system` names a program's packages, the viewer it starts with and the layout of its desktop; a package is in at most one system, and *Start Application* opens the program. ([The environment, on paper](looking-ahead/the-environment-on-paper.md), [136](part-15-environment/136-systems.md))

<a id="system-call"></a>
**System call.** How a program asks an operating system's kernel to do
something it may not do itself, such as read a disk. The program hands over a
request, is put to sleep if the answer is not ready, and wakes with the result.
Quokka's [host requests](#host) are the same shape: the computation is the
program and the host is the kernel.
([31](part-5-the-image/31-asking-the-outside-world.md))

<a id="tag"></a>
**Tag.** A few bits inside a word saying what kind of value it holds. Quokka
uses the low three bits, which are free because heap objects are aligned to
8-byte boundaries. A *tagged word* is a value plus its tag.
([1](part-1-substrate/01-one-word-for-everything.md))

<a id="tagbody"></a>
**tagbody.** The primitive iteration construct: a body with labels that `go` jumps to. Almost never written directly; `do`, `dolist` and `loop` are macros that expand into it. ([13](part-2-reading-and-running/13-the-special-operators.md))

<a id="tail-call"></a>
**Tail call.** A call whose result is immediately the result of the enclosing function, so the caller's [frame](#frame) is no longer needed. Eliminating it is what makes recursive loops run in constant space — which matters in Lisp, where recursion *is* iteration. ([10](part-2-reading-and-running/10-functions-and-scope.md))

<a id="tail-position"></a>
**Tail position.** The place of a form whose value becomes, with nothing more done, the value of the function around it: the last form of a body, or either branch of an `if` that is itself in tail position. A call there is a [tail call](#tail-call). ([10](part-2-reading-and-running/10-functions-and-scope.md))

<a id="theme"></a>
**Theme.** What colour each [ink](#ink) is, in a light page and a dark one, and how a few named roles look. In Quokka a Lisp object the world sends to the page as data, which `define-ink` and `shade` add to. ([113](part-13-presentations/113-colours-a-program-can-name.md))

<a id="thread-local-storage"></a>
**Thread-local storage.** A block of memory each thread has for itself. SBCL keeps there a thread's own value of each special variable it binds, at an index the variable has in every thread; Quokka does the same with a *bindings vector* per process, so a switch between processes changes one register and touches no binding. ([105](part-13-presentations/105-a-value-cell-for-each-process.md))

<a id="three-way-merge"></a>
**Three-way merge.** Bringing together two changed copies of a text with the help of a third, the [base](#base) both came from: what only one side changed is taken, and what both changed differently is a conflict for a person to settle. `diff3` and Git do it by lines, and Quokka by definitions. ([143](part-15-environment/143-a-home-on-the-disk.md))

<a id="tombstone"></a>
**Tombstone.** A mark left where something was removed, so that a copy or a reference that has not heard of the removal is not mistaken for something new or broken. ([144](part-15-environment/144-what-a-page-remembers.md))

<a id="tier"></a>
**Tier.** One of the three stages in which Quokka's Common Lisp subset grows, each the minimum needed to unlock a phase. Tier 0 is enough to run the compiler; tier 1 is the self-hosting core, with packages, the reader and printer in Lisp, bignums, floats and arrays; tier 2 is what the environment needs. Most of tier 2 is built: CLOS, conditions and restarts, the debugger, streams a program defines and `loop`. The rest of `format`, the pretty printer and pathnames are still to come. ([34](part-6-self-hosting/34-standing-on-its-own.md), [73](part-7-objects/73-classes.md), [107](part-13-presentations/107-loop.md))

<a id="tile"></a>
**Tile.** A viewer's place on the screen: its frame, with the title and the command bar, and the viewer itself. The tiles fill the surface as a tree of splits, which `open-viewer` divides further; each part of a split has a weight, its share of the room, and dragging the gap between two tiles changes the weights. ([112](part-13-presentations/112-objects-on-the-screen.md), [137](part-15-environment/137-moving-the-gap-between-tiles.md))

<a id="token"></a>
**Token.** A run of characters the reader collects up to whitespace or a terminating [reader macro](#reader-macro) character, then turns into a number or a symbol. `\` and `|...|` escape characters inside one. ([38](part-6-self-hosting/38-reading-in-lisp.md))

<a id="tortoise-and-hare"></a>
**Tortoise and hare.** Floyd's way of finding a cycle in a chain of links with no memory beyond two pointers: one moves a link at a time and the other two, and they meet only if the chain comes round on itself. Quokka's `%proper-list-p` uses it, so a circular list is answered nil and not walked for ever. ([45](part-6-self-hosting/45-sequences.md))

<a id="torture-mode"></a>
**Torture mode.** A build setting that makes rare conditions happen constantly —
here, collecting garbage at every opportunity and checking the heap afterwards —
so latent bugs fail on the first test run rather than the thousandth.
([6](part-1-substrate/06-cheneys-algorithm.md))

<a id="topological-sort"></a>
**Topological sort.** Putting things in an order in which each comes after everything it depends on, as a file is loaded after the packages it uses. There is one exactly when nothing depends on itself by way of the others. ([139](part-15-environment/139-a-system-written-as-files.md))

<a id="tracing"></a>
**Tracing.** Following references from the [roots](#root) to find everything
[reachable](#reachable). Also the thing you must *not* do to a string's
characters, which are not references.
([3](part-1-substrate/03-what-is-alive.md))

<a id="trampoline"></a>
**Trampoline.** A small piece of code whose only job is to jump into
something else. Quokka's host uses a four-instruction one to call a compiled
Lisp function on the VM, so that a compiled image never needs the interpreter.
([32](part-5-the-image/32-a-world-made-of-bytecode.md))

<a id="transaction"></a>
**Transaction.** A group of changes made together or not at all. In a Quokka [store](#store), `with-transaction` notes each write in a log; when its body ends normally the log becomes one journal entry, and when it does not, the log is read newest first to undo the changes. ([116](part-13-presentations/116-a-store-that-remembers.md))

<a id="transcendental-function"></a>
**Transcendental function.** A function such as `sin`, `exp` or `log` that no finite sequence of additions and multiplications computes exactly. Maths libraries compute them to within a last-bit error, and different libraries differ in that bit, which is why Quokka uses one library, `libm`, on every target. ([48](part-6-self-hosting/48-floats.md))

<a id="transparent-to-values"></a>
**Transparent to values.** Said of a form that returns however many values
its last form returned — `block`, `let`, `progn`, `if`, `unwind-protect` and
most others. Mostly free here, because a form in [tail position](#tail-call)
never re-delivers; the three that were not free each read the value register
and delivered it again, which was *almost* right. ([23](part-2-reading-and-running/23-more-than-one-answer.md))

<a id="trap-floating-point"></a>
**Trap (floating-point).** Stopping with an error when a float operation overflows, divides by zero or has no answer, instead of quietly producing an infinity or a [NaN](#nan). SBCL traps those three, and so does Quokka, by checking each result in Rust. ([48](part-6-self-hosting/48-floats.md))

<a id="tree-shaking"></a>
**Tree shaking.** Removing from a program everything not reachable from its starting point, as a [garbage collector](#garbage-collection) removes what is not reachable from its roots. It fails on code reached by a name computed at run time. LispWorks calls it *delivery*. Quokka's design planned it for exporting an application, which is done by building a new world instead. ([The environment, on paper](looking-ahead/the-environment-on-paper.md), [140](part-15-environment/140-an-application-as-a-web-page.md))

<a id="two-s-complement"></a>
**Two's complement.** How machines store signed integers: the top bit counts as a large negative value. A fixed width therefore holds one more negative number than positive, so negating the most negative one overflows. Common Lisp's bit operations behave as if every integer were stored this way, infinitely wide; Quokka stores bignums as sign and magnitude and converts for `logand` and its relatives. ([39](part-6-self-hosting/39-printing-in-lisp.md), [47](part-6-self-hosting/47-bignums.md))

<a id="two-phase-commit"></a>
**Two-phase commit.** A protocol that makes several stores of data, each with its own log, change together or not at all: each first promises it can make its part of the change, and only when all have promised are they told to make it. Quokka's stores do not use one; a transaction belongs to one store. ([116](part-13-presentations/116-a-store-that-remembers.md))

<a id="type-specifier"></a>
**Type specifier.** A Lisp object naming a set of objects: a symbol such as `integer`, a list such as `(integer 0 9)` or `(or string symbol)`, or a name a program gave one with `deftype`. `typep` asks whether one object is in the set, `subtypep` whether one set lies inside another. ([72](part-7-objects/72-what-is-a-type.md))

<a id="typed-argument"></a>
**Typed argument.** An argument of a [command](#command) given as text on the command line instead of by clicking an object, as CLIM's `accept` reads one: *New System shop*. An argument can be typed when its [presentation type](#presentation-type) is a kind of string or has a `parse-input` method, which turns the text into the object or says why it cannot. ([136](part-15-environment/136-systems.md))

<a id="unbound"></a>
**Unbound.** A variable or function cell with no value at all, which is not `nil`, since `nil` is a value. Reading one is an error. Inside, the cell holds a marker only Rust can see, so that the difference between "this variable does not exist" and "this variable holds the empty list" is one the system can tell; `boundp` asks, and `makunbound` puts the marker back. ([8](part-2-reading-and-running/08-text-becomes-structure.md), [44](part-6-self-hosting/44-the-last-three.md))

<a id="undo-history"></a>
**Undo history.** The logs of a store's last transactions, which `store-undo` reverses newest first. Each log is the one the transaction kept to undo itself if it failed. Replay rebuilds the history after a reload, from the values it overwrites. ([127](part-14-tables/127-undo.md))

<a id="uninterned-symbol"></a>
**Uninterned symbol.** A symbol that is not in the [obarray](#obarray), so
reading its printed name produces a *different* symbol. Nothing a program can
type refers to it; only whoever holds the object does. See [gensym](#gensym).
([15](part-2-reading-and-running/15-code-that-writes-code.md))

<a id="unit-of-compilation"></a>
**Unit (of compilation).** What the compiler treats as one piece of work: a line typed at a terminal, a file given to `load`, or an entry at the listener. When a unit ends, Quokka warns of every function or variable it used that nobody has defined. ([85](part-9-definitions/85-who-uses-what.md), [103](part-13-presentations/103-a-tutorial-for-every-gate.md))

<a id="unit-in-the-last-place-ulp"></a>
**Unit in the last place (ulp).** The gap between a floating-point number and the next one, and so the smallest error a result can have. Most C libraries promise their logarithms and hyperbolic functions to within one ulp, not exactly, which is why two of them can disagree in the last digit. ([56](part-6-self-hosting/56-small-functions.md))

<a id="universal-time"></a>
**Universal time.** Common Lisp's count of seconds since the start of 1900, Greenwich time. The host gives the time in milliseconds since 1970, and `get-universal-time` adds the seventy years between. ([108](part-13-presentations/108-a-beginners-first-pages.md))

<a id="unwinding"></a>
**Unwinding.** Discarding frames until one matches, running any cleanups passed on the way. The third half-step of the machine, and what every non-local exit is made of. ([14](part-2-reading-and-running/14-leaving-early.md))

<a id="upgrading"></a>
**Upgrading (an element type).** Replacing the element type a program asks an array for with the nearest one the implementation can store: CLHS lets an implementation keep only a few specialised kinds of array. Quokka's are `t`, `character`, `bit`, `nil`, and since phase 5 `(unsigned-byte 8)` and `double-float`, kept packed, so `(make-array 3 :element-type 'fixnum)` makes an array of `t`, `base-char` upgrades to `character`, and `(integer 0 255)` to `(unsigned-byte 8)`. `upgraded-array-element-type` says what a type upgrades to. ([55](part-6-self-hosting/55-arrays.md), [72](part-7-objects/72-what-is-a-type.md), [106](part-13-presentations/106-bytes-and-doubles.md))

<a id="value"></a>
**Value.** One piece of Lisp data as the machine holds it: in Quokka, exactly one
64-bit word, either the data itself or a reference to somewhere in the heap.
([1](part-1-substrate/01-one-word-for-everything.md))

<a id="value-cell"></a>
**Value cell.** The place a variable's value is kept. A symbol's value cell holds its global value; each [process](#process) that binds a special variable has a value cell of its own for it, in its [bindings vector](#bindings-vector), which hides the global one while the binding lasts. ([9](part-2-reading-and-running/09-what-a-form-means.md), [35](part-6-self-hosting/35-variables-that-follow-the-call.md), [105](part-13-presentations/105-a-value-cell-for-each-process.md))

<a id="verifier"></a>
**Verifier.** A check run on a compiled function before it is used, walking every instruction it can reach and tracking how deep the stack would be. It refuses a jump into the middle of an instruction, a pop with nothing to pop, two paths that disagree about the depth, and code that runs off its end. The idea is the Java virtual machine's. ([27](part-3-compiling/27-leaving-early-again.md), [29](part-4-the-compiler/29-compiling-a-whole-file.md))

<a id="viewer"></a>
**Viewer.** An object that shows something in a [tile](#tile) and draws itself again when asked: the listener, an inspector, a program's own. In Quokka an instance of a subclass of `viewer`, whose `display-viewer` method draws its contents as output records; `define-viewer` defines one. The name is Oberon's. ([The environment, on paper](looking-ahead/the-environment-on-paper.md), [96](part-12-display/96-output-records.md), [112](part-13-presentations/112-objects-on-the-screen.md))

<a id="virtual-time"></a>
**Virtual time.** A mode of a headless browser in which its clock runs as fast as there is work and stops when there is none, so that a test of a page is quick and gives the same answer every run. It does not wait for the file system, so a page that keeps worlds is tested in real time instead. ([117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="vm"></a>
**VM.** Virtual machine: a program that behaves like a computer for the language
running on it, with its own memory and instructions. Quokka's is written in Rust
and does what a Lisp machine's hardware once did. ([25](part-3-compiling/25-a-machine-made-of-instructions.md))

<a id="wai-aria"></a>
**WAI-ARIA.** The web's vocabulary for telling assistive technology, such as a screen reader, what each part of a page is: a *role* (region, menu, list box) and a name. Quokka's page gives tiles, menus and completion lists their roles. ([122](part-14-tables/122-events-are-objects.md))

<a id="wake-up"></a>
**Wake-up.** What a [process](#process) waiting for something receives when it happens: whoever makes it happen calls `%process-wake` on the object waited for, and every process [parked](#parking) on that object runs again and tests whether it can go on. ([104](part-13-presentations/104-waiting-that-parks.md))

<a id="web-worker"></a>
**Web worker.** A thread a web page starts, with its own memory and no access to the page's elements; the two exchange messages. The page checks each snapshot in one, in a machine of its own, so that the frames the page draws do not wait for it. ([117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="webassembly-wasm"></a>
**WebAssembly (WASM).** A compact instruction format that runs inside a web
browser at close to native speed. Quokka compiles to it, which is why the VM
must be able to stop and hand control back.
([2](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md))

<a id="who-calls-index"></a>
**Who-calls index.** A table from each function to the functions that call it, kept up to date by the compiler, so that an environment can answer "used by" at once. SBCL and Genera keep one; Quokka's `who-calls` answers from the references the compiler notes for each definition. ([The environment, on paper](looking-ahead/the-environment-on-paper.md), [85](part-9-definitions/85-who-uses-what.md))

<a id="whole-form-whole"></a>
**Whole form (`&whole`).** In a macro lambda list, `&whole w` binds `w` to the entire macro form, head included: in `(defmacro show (&whole w arg) ...)`, the call `(show x)` binds `w` to `(show x)`. Inside a nested pattern, or in `destructuring-bind`, it binds the list that pattern matches. ([64](part-6-self-hosting/64-what-a-macro-is-given.md))

<a id="world"></a>
**World.** One running Quokka: its heap, with every definition, object and process in it. Saved to a file, a world is an [image](#image) and resumes where it was. The browser page keeps several worlds in storage of its own, each as its last [snapshot](#snapshot) and the [journals](#journal) written since, and lists them on its start page. ([7](part-1-substrate/07-saving-a-world.md), [117](part-13-presentations/117-a-world-that-keeps-itself.md))

<a id="wrapper"></a>
**Wrapper.** The object an [instance](#instance) points to that belongs to its class and lists the names of its slots in the order its slot vector keeps them. Replacing an instance's wrapper and slot vector lets a redefined class give its old instances new slots while they stay the same objects; this is PCL's representation. ([73](part-7-objects/73-classes.md))

<a id="write-barrier"></a>
**Write barrier.** Machinery that notices when an old object is made to point at
a new one. A [generational](#generational-collector) collector needs it; Quokka's copying collector does not, but the barrier is in place already: `note_store` is called by every function that stores a reference into an existing object, and does nothing yet. ([6](part-1-substrate/06-cheneys-algorithm.md))

<a id="write-ahead-logging"></a>
**Write-ahead logging.** Recording a change in a log before making it, so that after a crash the log can be replayed. The technique databases use. Quokka's journalled stores log commands, such as *add this card*, rather than every write to every object. ([116](part-13-presentations/116-a-store-that-remembers.md))
