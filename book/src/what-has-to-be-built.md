# What has to be built

If you have never built a language before, the hardest part is not any
individual piece. It is that you cannot see the shape of the whole thing, so you
cannot tell what to do first, or why anyone would do it in that order.

This chapter is the map. It says what the parts are, what each is for, and why
they arrive when they do. Nothing here is Quokka-specific. Every language
implementation has to answer these questions; they just answer them
differently.

No prior knowledge is assumed. If a word here is new, it is explained here or in
the [glossary](glossary.md).

## The problem, stated plainly

You type this:

```lisp
(* 6 7)
```

and something prints `42`.

Between those two events, a surprising amount has to happen. Text has to become
structure. Structure has to become action. The number 42 has to exist somewhere
in the machine's memory, in a form that can be handed around and eventually
printed. And when the program is finished with it, that memory has to come back,
or the system eventually runs out.

A **language runtime** is the machinery that makes all of that happen. It is not
the language; the language is the rules about what `(* 6 7)` means. The runtime
is the thing that actually does it.

## The five parts

Almost every runtime is built from the same five pieces.

```text
   text                                                     behaviour
     │                                                           ▲
     ▼                                                           │
 ┌────────┐    ┌───────────┐    ┌─────────────┐    ┌───────────┐ │
 │ reader │───▶│  values   │───▶│  evaluator  │───▶│  printer  │─┘
 └────────┘    └───────────┘    └─────────────┘    └───────────┘
                     │                 │
                     ▼                 │
              ┌─────────────┐          │
              │    heap     │◀─────────┘
              │  + collector│
              └─────────────┘
```

1. The **reader** turns text into structure. You type `(* 6 7)`, and the
   reader produces something the machine can work with: a list containing the
   symbol `*` and the numbers 6 and 7. In most languages this part is called a
   *parser* and it is a large, fiddly thing. In Lisp it is unusually small, for
   a reason we will come to.
2. A **value** is a piece of data as it is represented in memory. The number
   42, the character `q`, a list and a function all have to be *some
   arrangement of bits*, and something has to be able to tell which is which.
   This sounds like plumbing. It turns out to constrain everything else.
3. The **heap** is a big region of memory where values that are too big to fit
   in one machine word actually live. A list, a piece of text or an object
   occupies space in the heap, and something has to hand that space out.
4. The collector takes memory back. Memory is finite, and a program running
   for an hour will create millions of values it then stops needing.
   Something has to notice that and reclaim the space. This is **garbage
   collection**: the system works out, automatically and while the program
   runs, which values nobody can reach any more, and takes their memory back.
   You never write "I am finished with this"; it is deduced.
5. The **evaluator** is the part that actually runs your program. It takes the
   structure the reader produced and *does* it: looks up what `*` means, works
   out 6 and 7, multiplies them.

There is one more, which is not really a part but is how you meet the system.
The **REPL**, short for Read, Eval, Print, Loop, is a prompt that reads what
you type, evaluates it, prints the result, and comes back for more. Lisp
invented this in 1964 and it is now everywhere: a Python prompt, a browser
console, a database shell. It is four of the five parts wired in a circle,
which makes it the cheapest possible way to have something to show.

## Why Lisp makes this unusually tractable

Here is the trick that makes Lisp a sensible thing to build first, and it is
worth understanding before anything else.

In most languages, the text you write and the data your program manipulates are
entirely different worlds. `if (x > 3) { ... }` is syntax; it becomes a *parse
tree*, an internal structure that only the compiler sees, in a form that has
nothing to do with the strings and numbers your program works on.

In Lisp they are the same thing.

```lisp
(* 6 7)
```

is not special syntax. It is a **list** containing three items: the symbol `*`,
the number 6, the number 7. Exactly the same kind of list you would get from
writing a list of data. Lisp's syntax *is* its data structure, and both are
called an **S-expression** (short for "symbolic expression").

This has two large consequences:

- The reader is tiny. It produces lists. It does not need to know about `if`
  or function definitions or operator precedence, because there is no
  precedence and no statement grammar. Everything is a list.
- The evaluator consumes the same structure the reader produces. There are no
  separate parse-tree types, only one representation, used by everything.

And a third, which is the reason Lisp people make such a fuss: since code is
data, a program can build and manipulate programs as easily as it manipulates
lists. That is what *macros* are, and it is what makes a Lisp system able to
extend its own language.

### Lists, and two strange names

Lisp builds lists out of a piece called a **cons cell** — a tiny box with two
slots. The first slot holds an item; the second holds the rest of the list.

```text
   (10 20 30)

   ┌────┬───┐    ┌────┬───┐    ┌────┬─────┐
   │ 10 │ ──┼───▶│ 20 │ ──┼───▶│ 30 │ nil │
   └────┴───┘    └────┴───┘    └────┴─────┘
```

`nil` marks the end. It also means false, and it is the empty list — one value
doing three jobs, which is very Lisp.

The two slots have names you will meet constantly: **car** (the item) and
**cdr** (the rest, pronounced "could-er"). The names are terrible and they are
historical: on the IBM 704 in 1958, the two halves of a machine word were
reached by instructions called "Contents of the Address Register" and "Contents
of the Decrement Register". The machine is sixty-five years gone and the names
stayed. Read them as "first" and "rest" and you have lost nothing.

Building everything out of one two-slot box is why the representation of that
box matters so much, and why it gets special treatment throughout this book.

## The order things have to happen in

Now the part that is genuinely hard to see from outside: why build them in a
particular order?

Some of it is obvious dependency. You cannot write a collector without a heap to
collect. You cannot build a heap without knowing what a value looks like, since
the heap is full of them. So:

```text
  values  ──▶  heap  ──▶  collector  ──▶  reader  ──▶  evaluator
```

The reader needs the heap because reading `(10 20 30)` *allocates* — it builds
those cons cells. The evaluator needs everything.

But there is a second ordering principle that is much less obvious, and getting
it wrong is how projects like this go badly.

> **Contracts come before implementations.**

Some decisions are contained: you can change them later by rewriting one file.
Others are *pervasive*: they appear in the signature of every function you will
ever write, and changing them later means rewriting everything.

The garbage collector is the first kind. It is a few hundred lines in one file,
and it can be replaced without anything outside noticing.

The rule about *how the rest of the code is allowed to touch the heap* is the
second kind. It determines what every allocation returns and what every function
takes. By the time there is a reader and an evaluator, it is in hundreds of
places.

So the pervasive decision has to be made first, even though it sounds like a
detail and the collector sounds like the main event. That is why chapter 4 of
this book is about a contract, and chapter 6, three chapters later, is the
collector itself.

The general lesson applies well beyond language runtimes. What you have to
decide early is settled by how entangled a decision is with everything else,
not by how sophisticated it is.

### And one more ordering, which is the whole strategy

There is a third kind of order at work, and it is strange enough to have its
own chapter. The compiler is written *in Lisp*, the language it compiles,
so something must be able to run Lisp before the compiler exists. That
something is a deliberately slow tree-walking interpreter, written in Rust,
which is what most of this book builds. It runs the compiler exactly once, and
is then never needed again.

[The thing that builds itself](the-bootstrap.md) tells that idea in full, and
why the shape of the whole project follows from it.

## The constraint that cuts across everything

Quokka adds one requirement that most runtimes do not have, and it reshapes the
most important piece.

Quokka runs in a web browser.

A browser tab runs your code on a single thread, and it cannot interrupt you.
Once the page calls into your code, the browser gets control back when you
return, and not before. So a program that loops forever does not just loop; it
freezes the tab. No repainting, no clicks, no typing, until the browser offers
to kill the page.

Which means the evaluator must be able to **stop in the middle of a computation
and resume later**. And that turns out to be an enormous constraint, because the
natural way to write an evaluator, a function that calls itself for
sub-expressions, cannot stop. Its state lives on the host language's call
stack, and returning destroys it.

So the evaluator has to be built inside out: as a machine with explicit state
that takes one small step at a time. That is chapter 2, and it is the single
most consequential decision in the system. It also, unexpectedly, pays for
three other things, which is a recurring shape worth watching for.

## The map

The work runs in **phases**, each ending at a **gate**: something we can
show working, through the real program, before the next phase starts. The
first plan had seven phases. The review after phase 4 found that the
tutorials written as the system's target had never been run, made each of
them the gate of a phase, and so the roadmap became nine phases, numbered 0
to 8 (chapter 103). The phases, their gates and where they stand come from
`docs/design.md`:

| Phase | Its gate | Where it stands |
| --- | --- | --- |
| 0 · Spike | `(fact 20)` runs; the collector survives a stress test | done, Part II |
| 1 · Bytecode and image | an image saves, reloads and resumes where it left off | done, Part V |
| 2 · Self-hosting | the compiled compiler reproduces itself; tier 1 is measured against the standard's tests | met 25 Nov 2026, chapter 71 |
| 3 · Conditions and processes | a function is fixed from inside its error and its frame retried | met 27 Nov 2026, chapter 93 |
| 4 · Renderer and live text | a form is edited and evaluated in the browser | met 27 Nov 2026, chapter 99 |
| 5 · Presentations and commands | the Tower of Hanoi tutorial runs as written, and a reload keeps the listener | met 2 Dec 2026, chapter 121 |
| 6 · Tables, fields and stores | the Rolodex tutorial runs as written and survives a reload | met 3 Dec 2026, chapter 129 |
| 7 · The environment | the Tower of Hanoi and the Rolodex run as written, in full | next |
| 8 · Frames, keys, images and sound | the Quokka Hop tutorial runs at 60 frames a second | to come |

The book follows the phases. Part I builds the substrate: everything
underneath the evaluator. Part II turns text into behaviour, and ends by
asking whether any of it is correct. Together they are **phase 0 and tier
0**: `(fact 20)` runs, the collector survives being run at every
opportunity, and at the end of phase 0 seventeen files of Common Lisp agreed
with a real one. Part III starts **phase 1**, where the language stops being
defined in Rust; its first chapters were written before the work and say so
at the top, and the later ones tell where the plan went differently. Part IV
is the compiler, which is a Lisp program rather than a piece of the runtime,
a different kind of thing. Part V is the image, where the system learns to
save itself to a file and start from one, and where two decisions made in
Part I for unrelated reasons turn out to be what makes it possible.

Phase 1's gate is an image that saves, reloads and resumes a computation it
stopped in the middle of, and since chapter 32 the world inside that image
is compiled, with nothing interpreted left in it. Chapter 33 checks that the
compiled world agrees with the interpreted one on every test file, and with
that phase 1 is finished: the language is defined by a Lisp file compiled
by itself, and the interpreter is only what builds the first image. Part VI is
**phase 2**, self-hosting, and it opens as Part III did: with a plan written
before the work. The compiler is shown to compile itself into exactly the
same code at chapter 42, in the middle of the part; the chapters after it
build the rest of tier 1 and measure it against the standard's own test
suite, and chapter 71 meets the gate.

Part VII begins **phase 3**, which builds towards a debugger in which a
function can be fixed from inside an error and the call retried. It starts
with objects: first a type system, then CLOS, the object system that the
condition system and every later tool dispatch through. Part VIII builds the
condition system on it: conditions that are objects, handlers that run where
the error happened, and restarts.

Part IX gives a world a memory of its own definitions. Each one keeps the
text it was defined from, with its comments (chapter 84), and the world
notes what each definition uses, so that when a macro changes it can find
the functions compiled with the old one and compile them again (chapter 85).

Part X is the stack as a debugger sees it. Chapter 86 makes every frame
keep the call that made it, and chapter 87 leaves everything above a frame
and runs its call again. Chapter 88 lets a running world wait for a person
to type, and chapter 89 puts restarts, kept definitions and kept calls
together into a debugger in the terminal.

Part XI is processes. Chapter 90 lets the machine take turns between
computations, each with its own stack, and chapter 91 gives programs
threads and locks under SBCL's names. Chapter 92 adds channels in the
manner of Go, and the plan for using more than one processor, which is
decided and not built. Chapter 93 meets phase 3's gate through the real
program. The story of processes does not end here: two chapters of Part
XIII, 104 and 105, change how a process waits and where its special
bindings live.

Part XII is **phase 4**, the display. Chapter 94 sets out the protocol
between a world and the page it draws on, chapter 95 lets a program define
streams of its own, and chapter 96 turns output into records the world
keeps. Chapter 97 is the renderer that draws them in the page, chapter 98
the listener, a read-eval-print loop in which any earlier form can be edited
and run again, and chapter 99 meets the gate. Chapter 100 adds pictures,
drawn as SVG.

Part XIII is **phase 5**, the largest. It opens with the review after phase
4: what it measured and how five costs came down (chapter 101), what went
wrong when something failed (102), and how each tutorial became a phase's
gate (103). Chapters 104 to 106 are the phase's one change of the image
format: processes that park when they wait, a value cell for each process,
and arrays packed a byte or a double to an element. Chapters 107 to 109 are
`loop` and the rest of what a beginner following a book meets first, and
the faults those let the test suite find. Then the screen: chapter 110
keeps it turning while a form runs, chapter 111 settles which of two
matching records survives a redraw, chapter 112 adds presentations,
commands and the inspector, and chapter 113 themes as Lisp objects. Chapter
114 is the first round of speed work, chapter 115 the slot protocol a
store needs, chapter 116 stores with a journal, chapter 117 a world in a
browser tab that keeps itself, chapter 118 the system's own source in the
world, chapter 119 help while you type, chapter 120 the third round of speed
work, and chapter 121 meets the gate, with the Tower of Hanoi tutorial run
as a test.

Part XIV is **phase 6**, tables, fields and stores. Chapter 122 makes
events objects that a viewer handles by methods, and lets every part of the
screen be reached from the keyboard. Chapter 123 adds tables, laid out by
the page, chapter 124 fields bound to places and checked by their
presentation types, chapter 125 commands that take more than one argument
or ask first, chapter 126 layouts of named slots, chapter 127 undo, and
chapter 128 files kept in the world. Chapter 129 meets the gate, with the
Rolodex tutorial run as a test, and chapter 130 lets a viewer draw again
only the rows whose inputs changed.

Part XV is **phase 7**, the environment, and is being written as it is
built. Chapter 131 gives a definition an editor of its own, whose text is
installed by running it in the listener, chapter 132 the browser that
lists every package's definitions, chapter 133 opens a package as one
text, whose install changes only what was changed in it, chapter 134
gives the environment several desktops, one per task, and chapter 135 a
help that lists every command and every key. Chapter 136 names a program's
packages as a system, chapter 137 lets the gap between two tiles be
dragged, chapter 138 adds commits of a system's definitions, rolling back
to one, and save points of the whole world, chapter 139 writes a
system as files that another world can load, chapter 140 puts one into
a web page that runs by itself, and chapter 141 gives the debugger a tile,
in which a failed call is mended and made again. Chapter 142 meets the
phase's gate: the Tower of Hanoi and the Rolodex tutorials, followed from
their own text to the end, chapter 143 keeps a system's packages as files on
the disk, in step with the world in both directions, and chapter 144 has an
exported page keep its user's data from one version of the program to the
next.

The last chapter, *The environment, on paper*, is the design of what a
person sees and uses once the phases are done, written before phase 4
began. Phases 4 to 6 have built much of it, and it says what and where.

Each chapter answers one question.

| | Chapter | The question it answers |
| --- | --- | --- |
| 1 | [One word for everything](part-1-substrate/01-one-word-for-everything.md) | How is a piece of data represented, and how do you tell a number from a list? |
| 2 | [Why the interpreter cannot call itself](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md) | How can a computation stop halfway and continue later? |
| 3 | [What is alive?](part-1-substrate/03-what-is-alive.md) | How does a system work out which memory is still wanted? |
| 4 | [Rooting](part-1-substrate/04-rooting.md) | How does the implementation language take part without breaking that? |
| 5 | [Objects in the heap](part-1-substrate/05-objects-in-the-heap.md) | What is actually stored in memory, and how do you find where one thing ends? |
| 6 | [Cheney's algorithm](part-1-substrate/06-cheneys-algorithm.md) | How is the memory actually reclaimed? |
| 7 | [Saving a world](part-1-substrate/07-saving-a-world.md) | How can an entire running system be written to a file and brought back? |
| 8 | [Text becomes structure](part-2-reading-and-running/08-text-becomes-structure.md) | How does typed text become objects in the heap — and why is that small in Lisp? |
| 9 | [What a form means](part-2-reading-and-running/09-what-a-form-means.md) | How does a list become an answer, and why must some forms be special? |
| 10 | [Functions and scope](part-2-reading-and-running/10-functions-and-scope.md) | How do you define a function, where do its variables live, and why can it call itself forever? |
| 11 | [The trouble with nil](part-2-reading-and-running/11-the-trouble-with-nil.md) | What happens when one value does three jobs? |
| 12 | [Agreeing with something else](part-2-reading-and-running/12-agreeing-with-something-else.md) | How do you find out whether any of this is *right*? |
| 13 | [The special operators, one by one](part-2-reading-and-running/13-the-special-operators.md) | What are the twenty-five forms everything else is built from, and why those? |
| 14 | [Leaving early](part-2-reading-and-running/14-leaving-early.md) | How do you abandon a computation from the middle of it? |
| 15 | [Code that writes code](part-2-reading-and-running/15-code-that-writes-code.md) | How does a program extend the language it is written in? |
| 16 | [The prelude](part-2-reading-and-running/16-the-prelude.md) | Where does the Lisp that is written in Lisp actually live, and how does it get loaded? |
| 17 | [Why macros matter, and what hygiene is](part-2-reading-and-running/17-why-macros-matter.md) | Why is any of this worth it, and why do Scheme and Common Lisp disagree? |
| 18 | [What a parameter list can say](part-2-reading-and-running/18-lambda-lists.md) | How do optional, keyword and defaulted arguments work, when binding cannot evaluate anything? |
| 19 | [Things with an index](part-2-reading-and-running/19-things-with-an-index.md) | How do you store a run of things, and how does the collector know which words are references? |
| 20 | [Errors you can catch](part-2-reading-and-running/20-errors-you-can-catch.md) | How does an error stop being the end of the computation and become an object? |
| 21 | [Records, and a macro that writes ten functions](part-2-reading-and-running/21-records.md) | How does one line define a type, and how does `setf` learn a place it has never seen? |
| 22 | [The names with a percent sign](part-2-reading-and-running/22-the-percent-names.md) | What are all those `%` names in the prelude, and what is missing that they stand in for? |
| 23 | [More than one answer](part-2-reading-and-running/23-more-than-one-answer.md) | How can a form return two things, when the machine has one register for results? |
| 24 | [Why compile at all](part-3-compiling/24-why-compile-at-all.md) | The interpreter works — so what is a compiler actually for? |
| 25 | [A machine made of instructions](part-3-compiling/25-a-machine-made-of-instructions.md) | What does compiled code actually look like, and what runs it? |
| 26 | [Where is the variable?](part-3-compiling/26-where-is-the-variable.md) | How does an instruction say which value it means — and where does the speed come from? |
| 27 | [Leaving early, again](part-3-compiling/27-leaving-early-again.md) | How does compiled code abandon a computation, and how does a cleanup run in the middle of one? |
| 28 | [A compiler in the language it compiles](part-4-the-compiler/28-a-compiler-in-the-language-it-compiles.md) | What does a compiler actually do, and which of its decisions are permanent? |
| 29 | [Compiling a whole file](part-4-the-compiler/29-compiling-a-whole-file.md) | Why can a compiler compile the whole system and not be allowed to install any of it? |
| 30 | [Saving the world](part-5-the-image/30-saving-the-world.md) | How does a whole running system become a file, and come back? |
| 31 | [Asking the outside world](part-5-the-image/31-asking-the-outside-world.md) | How does a program read a file when the VM may never wait? |
| 32 | [A world made of bytecode](part-5-the-image/32-a-world-made-of-bytecode.md) | How does a system built by an interpreter end up with no interpreted code in it? |
| 33 | [Two evaluators, one answer](part-5-the-image/33-two-evaluators-one-answer.md) | How do you know the compiled world means what the interpreted one meant? |
| 34 | [Standing on its own](part-6-self-hosting/34-standing-on-its-own.md) | What does it take for a system to rebuild itself, and how would you know it had? |
| 35 | [Variables that follow the call](part-6-self-hosting/35-variables-that-follow-the-call.md) | How can a binding be visible to code written somewhere else entirely? |
| 36 | [Whose symbol is it?](part-6-self-hosting/36-whose-symbol-is-it.md) | How can two programs each have a symbol called `FOO`? |
| 37 | [Eight characters to a word](part-6-self-hosting/37-eight-characters-to-a-word.md) | How should text sit in memory, and why not the encoding everyone else uses? |
| 38 | [Reading, in Lisp](part-6-self-hosting/38-reading-in-lisp.md) | How does a program change the syntax it is read with, and how do you know a new reader reads the old source the same? |
| 39 | [Printing, in Lisp](part-6-self-hosting/39-printing-in-lisp.md) | How does a printer write a symbol so the reader gets the same one back, and why can a right answer fail a test? |
| 40 | [The loop closes](part-6-self-hosting/40-the-loop-closes.md) | What is `eval` when nothing interprets, and what changes when the whole REPL is Lisp? |
| 41 | [The image rebuilds itself](part-6-self-hosting/41-the-image-rebuilds-itself.md) | How does a running world replace its own compiler without being compiled by a half-replaced one? |
| 42 | [The fixpoint](part-6-self-hosting/42-the-fixpoint.md) | How do you show a compiler reproduces itself, when its output can never be literally the same file twice? |
| 43 | [Places](part-6-self-hosting/43-places.md) | How does `incf` update a place it has never seen, evaluating each part once — and how do you add that without changing how the compiler compiles itself? |
| 44 | [The last three, and what a macro can see](part-6-self-hosting/44-the-last-three.md) | How does a program bind a variable whose name it computes, and how can a macro know what the code around it means? |
| 45 | [Lists, loops and sequences](part-6-self-hosting/45-sequences.md) | How do you write fifty similar functions without repeating yourself or paying for an abstraction at run time? |
| 46 | [A little language for output](part-6-self-hosting/46-format.md) | How does a template with loops and conditionals in it fill itself in, and why parse it before running it? |
| 47 | [Numbers without a ceiling](part-6-self-hosting/47-bignums.md) | How does an integer grow past the machine word, and which half of that belongs in Rust? |
| 48 | [Numbers with a point](part-6-self-hosting/48-floats.md) | Where does a 64-bit float live in a 64-bit tagged word, and how does it become text and back exactly? |
| 49 | [Measuring against the standard](part-6-self-hosting/49-ansi-test.md) | How much of Common Lisp does tier 1 cover, and how do you count a test that cannot run yet? |
| 50 | [What the first measurement asked for](part-6-self-hosting/50-first-gaps.md) | Which small gaps block the most tests, and how does a dynamic variable declared in one place stay dynamic only there? |
| 51 | [The rest of a symbol](part-6-self-hosting/51-symbol-cells.md) | What else does a symbol hold besides a value and a function, and how does a compiler stop a constant from being rebound? |
| 52 | [Printing for another Lisp to read](part-6-self-hosting/52-printing-for-another-lisp.md) | How do you print a list that contains itself, and how does a hash table key on an object the collector keeps moving? |
| 53 | [Compiling on request](part-6-self-hosting/53-compiling-on-request.md) | What is left for `compile` to do when everything is compiled already, and can a compiler change without changing how it compiles itself? |
| 54 | [When two packages disagree](part-6-self-hosting/54-packages-that-disagree.md) | What happens when two symbols of one name meet in a package, and how does a package choose in advance? |
| 55 | [Arrays, all of them](part-6-self-hosting/55-arrays.md) | How can an array grow and stay the same object, share another's elements, or have several dimensions, and what does Rust need to know about it? |
| 56 | [The small functions](part-6-self-hosting/56-small-functions.md) | How do you write twenty-three functions once, and why can't an oracle be trusted on the last bit of a logarithm? |
| 57 | [Bit fields](part-6-self-hosting/57-bit-fields.md) | How does an integer behave as an endless row of bits, and how can a `setf` place sit inside another place? |
| 58 | [The reader's last gaps](part-6-self-hosting/58-the-readers-last-gaps.md) | How does a readtable fold the case of names, how does the printer follow it, and where does a character's syntax type live? |
| 59 | [Hash tables, finished](part-6-self-hosting/59-hash-tables-finished.md) | How can a table find a key by its contents when Rust hashes it and Lisp compares it? |
| 60 | [Labels, limits and a counter](part-6-self-hosting/60-labels-and-limits.md) | How does a reader return an object that contains itself before the object is finished, and how do you measure a limit a program may rely on? |
| 61 | [Structures of their own](part-6-self-hosting/61-structures.md) | What does a record type need that a vector cannot give it, and how does one type extend another? |
| 62 | [What the sequence functions skipped](part-6-self-hosting/62-sequence-gaps.md) | How do you turn a list of failing tests into causes, and what does a standard ask for that a simpler implementation skips? |
| 63 | [The right error](part-6-self-hosting/63-the-right-error.md) | Why does the type of an error matter as much as the error, and how do you tell a loop from a budget that is too small? |
| 64 | [What a macro is given](part-6-self-hosting/64-what-a-macro-is-given.md) | What should a macro's expander receive, and what does a default form see when a parameter shadows a variable? |
| 65 | [An array that holds nothing](part-6-self-hosting/65-an-array-that-holds-nothing.md) | What is an array of element type `nil`, and what do you do when the standard and the oracle disagree? |
| 66 | [Functions named (setf name)](part-6-self-hosting/66-setf-functions.md) | How can a list be a function's name, and where do you keep such a function so that nothing else has to change? |
| 67 | [Lists that do not end in nil](part-6-self-hosting/67-list-gaps.md) | Which list functions must accept dotted and circular lists, and when are two hash tables `equalp`? |
| 68 | [What the compiler skipped](part-6-self-hosting/68-compiler-gaps.md) | Where do declarations go once a body has been rewritten, and why must `throw` look before it leaps? |
| 69 | [The last gaps](part-6-self-hosting/69-the-last-gaps.md) | How should a measurement count a test the oracle fails too, or one that cannot finish without a deferred feature? |
| 70 | [Ratios](part-6-self-hosting/70-ratios.md) | Why is `(/ 1 3)` neither 0 nor 0.333, and how does one number keep one representation? |
| 71 | [Phase 2 ends](part-6-self-hosting/71-phase-two-ends.md) | What does it mean that tier 1 is complete and measured, and what does it not mean? |
| 72 | [What is a type?](part-7-objects/72-what-is-a-type.md) | How can a program ask whether every object of one type is also of another? |
| 73 | [Classes](part-7-objects/73-classes.md) | How can a class be an object, and an instance of itself? |
| 74 | [Generic functions](part-7-objects/74-generic-functions.md) | How does a call choose its code by the classes of its arguments, and stay fast? |
| 75 | [Printing objects](part-7-objects/75-printing-objects.md) | How can a program decide how its own objects print, without slowing the printing of everything else? |
| 76 | [Changing classes](part-7-objects/76-changing-classes.md) | How do instances follow when their class is redefined, or when an instance is given another class? |
| 77 | [Method combination](part-7-objects/77-method-combination.md) | How can a generic function add up, collect or chain what its methods return, in a way the program defines? |
| 78 | [Looking inside objects](part-7-objects/78-looking-inside-objects.md) | How can a program ask a class or a generic function what it is made of, and how is a whole object system measured? |
| 79 | [Conditions are objects](part-8-conditions/79-conditions-are-objects.md) | How does an error become an object with slots and a report of its own, and what does a program define to have one? |
| 80 | [Handlers that do not unwind](part-8-conditions/80-handlers-that-do-not-unwind.md) | How does a handler run where the error happened, and decline, and how do two kinds of handler find each other on one stack? |
| 81 | [The machine's errors](part-8-conditions/81-the-machines-errors.md) | How does an error the machine finds become a condition that knows which value was wrong? |
| 82 | [Restarts](part-8-conditions/82-restarts.md) | How does the code that found an error offer ways out, and the code that knows what it wants choose one? |
| 83 | [Measuring conditions](part-8-conditions/83-measuring-conditions.md) | What did ansi-test find once `assert` and the condition system existed, and how was each failure explained? |
| 84 | [Definitions keep their source](part-9-definitions/84-definitions-keep-their-source.md) | How does a world remember what its definitions said, and which comments belong to each? |
| 85 | [Who uses what](part-9-definitions/85-who-uses-what.md) | How does a world know what a changed macro has left out of date, and recompile it? |
| 86 | [Frames keep their calls](part-10-frames/86-frames-keep-their-calls.md) | What does a backtrace need from the machine, and what does it cost every call to keep it? |
| 87 | [Retrying a frame](part-10-frames/87-retrying-a-frame.md) | How do you leave everything above a frame cleanly and run its call again, so that a fixed function takes over? |
| 88 | [Reading the console](part-10-frames/88-reading-the-console.md) | How does a world that the host drives wait for a person to type, in the middle of a computation? |
| 89 | [The debugger](part-10-frames/89-the-debugger.md) | How do restarts, kept definitions and kept calls become a place where you fix a function from inside its error? |
| 90 | [Taking turns](part-11-processes/90-taking-turns.md) | How does one machine run several computations, each with its own stack and its own special bindings? |
| 91 | [Threads](part-11-processes/91-threads.md) | What does a program see of processes, and how do threads share one world without corrupting it, the compiler included? |
| 92 | [Channels](part-11-processes/92-channels.md) | What are threads on one processor good for, and how do they talk without sharing, as Go's do? |
| 93 | [Phase 3 ends](part-11-processes/93-phase-three-ends.md) | What does it take to fix a function from inside its error and run it again, and what does that make possible? |
| 94 | [A screen the world does not own](part-12-display/94-a-screen-the-world-does-not-own.md) | How does a world draw on a page it does not own, and wait for a person without costing anything? |
| 95 | [Streams a program defines](part-12-display/95-streams-a-program-defines.md) | How can `format` write into something the library has never heard of? |
| 96 | [Output records](part-12-display/96-output-records.md) | How does output become objects the world keeps, and a viewer redraw only what changed? |
| 97 | [The renderer](part-12-display/97-the-renderer.md) | What is left for the page to do when the world decides what is on the screen, and how does it edit text it does not own? |
| 98 | [The listener](part-12-display/98-the-listener.md) | What is a read-eval-print loop whose every earlier form can be changed and run again, and how does the debugger come to the browser? |
| 99 | [Editing a form in the browser](part-12-display/99-editing-a-form-in-the-browser.md) | What does phase 4's gate show, and what is not there yet? |
| 100 | [Drawing](part-12-display/100-drawing.md) | How does a picture become records the world keeps, so that a redrawn shape moves instead of being made again? |
| 101 | [Measured for being right](part-13-presentations/101-measured-for-being-right.md) | What did a generic call, a slot, a new instance and the screen's flush cost when someone first measured them, and how did that come down? |
| 102 | [When something goes wrong](part-13-presentations/102-when-something-goes-wrong.md) | What must still happen when a computation is given up, two threads intern one name, or a person sets `*package*` to 5? |
| 103 | [A tutorial for every gate](part-13-presentations/103-a-tutorial-for-every-gate.md) | Why did the roadmap grow to nine phases, each ending at a tutorial that runs as written, and where does a warning go? |
| 104 | [Waiting that parks](part-13-presentations/104-waiting-that-parks.md) | How does a process wait for another without spinning, and the machine wait for a time without a clock? |
| 105 | [A value cell for each process](part-13-presentations/105-a-value-cell-for-each-process.md) | How does each thread see its own binding of a special variable without the switch between them walking anything? |
| 106 | [Bytes and doubles](part-13-presentations/106-bytes-and-doubles.md) | How are arrays of bytes and of doubles stored a byte or a double to an element? |
| 107 | [LOOP](part-13-presentations/107-loop.md) | Why port a forty-year-old macro instead of writing one, and what did it cost to make it fast enough? |
| 108 | [A beginner's first pages](part-13-presentations/108-a-beginners-first-pages.md) | What else does a newcomer following a book meet first, and why was each missing? |
| 109 | [What the tests had not run](part-13-presentations/109-what-the-tests-had-not-run.md) | What did two thousand tests find when `loop` let them run for the first time? |
| 110 | [The command loop keeps turning](part-13-presentations/110-the-command-loop-keeps-turning.md) | How does the screen keep turning while a form runs, and who may touch the records? |
| 111 | [Which record survives](part-13-presentations/111-which-record-survives.md) | When redisplay matches a fresh record with an old one, which is kept, and why does it matter? |
| 112 | [Objects on the screen](part-13-presentations/112-objects-on-the-screen.md) | How does output point back at objects, and a command become a button, a key and a menu entry at once? |
| 113 | [Colours a program can name](part-13-presentations/113-colours-a-program-can-name.md) | How does a theme move from the page's style sheet into Lisp, so that a program can define and shade a colour? |
| 114 | [Where the time went](part-13-presentations/114-where-the-time-went.md) | How do you find where a slow system spends its time, in Lisp and in the machine under it? |
| 115 | [Slots a metaclass can see](part-13-presentations/115-slots-a-metaclass-can-see.md) | How can a library see every write to an object's slots without slowing every other object? |
| 116 | [A store that remembers](part-13-presentations/116-a-store-that-remembers.md) | How does a collection of objects survive a crash between two snapshots? |
| 117 | [A world that keeps itself](part-13-presentations/117-a-world-that-keeps-itself.md) | How does a world in a browser tab survive a reload, or a crash, with no Save button? |
| 118 | [The system reads its own source](part-13-presentations/118-the-system-reads-its-own-source.md) | How can a world with no files beside it show the source of its own functions? |
| 119 | [Help while you type](part-13-presentations/119-help-while-you-type.md) | What must the screen decide by itself, at once, and what may it ask the program? |
| 120 | [The second look](part-13-presentations/120-the-second-look.md) | What does the machine work out again on every step, and when may it keep an answer? |
| 121 | [The tutorial as a test](part-13-presentations/121-the-tutorial-as-a-test.md) | How does a tutorial become a test, and what keeps the records on the page when a drawing changes order? |
| 122 | [Events are objects](part-14-tables/122-events-are-objects.md) | How does a program say which events it wants, so that the page knows what to send, and how is every part of the screen reached from the keyboard? |
| 123 | [Tables](part-14-tables/123-tables.md) | Who works out how wide a column is, when the world cannot measure its own text? |
| 124 | [Fields](part-14-tables/124-fields.md) | Where does the text in a field live while it is not yet a value, and how does a form say why Save does not apply? |
| 125 | [Commands that take more](part-14-tables/125-commands-that-take-more.md) | Where does a command's second argument come from, and how does a command ask first when nothing may wait? |
| 126 | [Slots](part-14-tables/126-slots.md) | How does a program name the places on the screen its viewers open into, without teaching the tree of tiles anything new? |
| 127 | [Undo](part-14-tables/127-undo.md) | How does a store take back its last change, and keep that ability across a reload without writing old values into its journal? |
| 128 | [Files](part-14-tables/128-files.md) | Where does a file go in a world that may live in a browser tab, and what does closing a stream that failed half way leave behind? |
| 129 | [The Rolodex as a test](part-14-tables/129-the-rolodex-as-a-test.md) | What did the Rolodex tutorial claim that was not true, and why could a reload not open its viewer? |
| 130 | [Drawing only what changed](part-14-tables/130-drawing-only-what-changed.md) | How can a viewer drawn again after every event leave alone the rows that did not change? |
| 131 | [An editor for one definition](part-15-environment/131-an-editor-for-one-definition.md) | Where is a definition changed, if not at the listener, and how does installing it keep everything the listener does with a form? |
| 132 | [The browser](part-15-environment/132-the-browser.md) | How do you find a definition among thousands, and how is a list of nine hundred rows drawn on a screen drawn again after every event? |
| 133 | [A package as text](part-15-environment/133-a-package-as-text.md) | How is a whole package changed as one text, when the world keeps it as separate definitions? |
| 134 | [Desktops](part-15-environment/134-desktops.md) | How does one screen become several, one per task, without anything that works on one screen learning that there are others? |
| 135 | [Help](part-15-environment/135-help.md) | How does the environment tell you every command you can type and every key, and stay true when anyone defines a new one? |
| 136 | [Systems](part-15-environment/136-systems.md) | How does a program kept in the world, as definitions in packages, get a name, a place in the browser and a command that starts it? |
| 137 | [Moving the gap between tiles](part-15-environment/137-moving-the-gap-between-tiles.md) | How does a drag between two tiles stay smooth when the world owns the layout, and how is a split named when it has no number? |
| 138 | [Commits, rolling back and save points](part-15-environment/138-commits-and-save-points.md) | How does a world that installs every edit at once give you a state to come back to, and how is a whole world restored without a half-restored one after a crash? |
| 139 | [A system written as files](part-15-environment/139-a-system-written-as-files.md) | How does a program leave its world as text, with the values that belong to it and without the data that does not? |
| 140 | [An application as a web page](part-15-environment/140-an-application-as-a-web-page.md) | How does someone without Quokka run your program, from one file and with nothing in it that you did not mean to send? |
| 141 | [The debugger in a tile](part-15-environment/141-the-debugger-in-a-tile.md) | How do you mend a failed call with the mouse, and have a reload do it again, when the debugger runs in another thread than the screen? |
| 142 | [Two tutorials, followed to the end](part-15-environment/142-two-tutorials-to-the-end.md) | How do you test a tutorial from its own text, and what does that find that a copy of its code does not? |
| 143 | [A home on the disk](part-15-environment/143-a-home-on-the-disk.md) | A definition was changed in the world and in its file. Which of the two is the new one? |
| 144 | [What a page remembers](part-15-environment/144-what-a-page-remembers.md) | A program was replaced by a newer version. How does the new one read the data the old one kept? |
| — | [The environment, on paper](looking-ahead/the-environment-on-paper.md) | What did we decide a person would see and use once phases 4 to 8 are built, and what changes when a program is a live database of definitions instead of a pile of files? |

Chapters 3 and 4 come before 5 and 6 because of the contracts-first rule: 3
explains what garbage collection needs, 4 settles the contract that follows from
it, and only then do 5 and 6 build the thing.

## What is not here yet

The language, the compiler that compiles itself, objects, conditions,
processes, the display and the environment of phase 7 are built. Four things
are still to come:

1. What the environment was designed with and does not have yet: change sets,
   pruning history, and an exported page that keeps what its user does.
   *The environment, on paper* describes them.
2. The rest of phase 8, whose gate is the Quokka Hop tutorial. Viewers drawn
   every frame, keys as events and the drawing functions exist; the name of
   a key, a key-up when a tile loses the focus, sound, images, and telling a
   game that its tile has stopped or started running do not. The tutorial's
   header in `docs/tutorials/quokka-hop.md` keeps that list. The two phases
   were the other way round until 4 Dec 2026 (#323), when we found that a
   program of more than a few forms wants an editor, and Quokka Hop is one.
3. Parts of Common Lisp that no phase has needed yet: the pretty printer,
   pathnames (a file is named by a string, chapter 128), complex numbers,
   `compile-file`, and the tools for watching a program run, `trace`,
   `step` and `apropos`. Each is on the list of what the measurement
   against the standard counts as deferred, `tests/ansi/deferred.lisp`.
   Binary files, and file hosts other than the image's, are later too
   (chapter 128, #257).
4. Using more than one processor: a pool of worker worlds, one per
   processor, is designed and not built (chapter 92, #132).

The environment of the first item is what Quokka is for, and Part I is
the floor under it.

### What the list said at first

When this chapter was first written the list had four entries. Three are
built and are told above: bytecode, a VM in Rust that runs a compact
instruction set and a compiler in Lisp that produces it (phase 1, Parts III
to V); self-hosting, the compiler compiling itself
into the same code (phase 2, chapter 42); and the rest of the language,
which grew by a clause a chapter as Parts II to XIV were written until it
was a paragraph naming most of the book, and ended by promising the rest of
the condition system and `loop` in phases 3 to 5. Those came in chapters 79
to 83 and 107. The fourth entry was the environment, "designed, not built",
and it is the first item of the list above: phases 4 to 6 built the
display, the listener and the first tools, and phase 7 is the rest.

## How to read this

In order, the first time. The chapters depend on each other and several of them
turn on a decision made two chapters earlier.

Each one opens with a short note saying where it fits. Code is real code from
the repository, sometimes shortened, never invented. Where something is not yet
built or not yet decided, the chapter says so rather than pretending. This book
is being written alongside the system, and some of it is genuinely unfinished.

And if a term goes past you, the [glossary](glossary.md) has every one of them in
a sentence.
