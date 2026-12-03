# Standing on its own

> **Where this fits.** Part V ended phase 1: Quokka starts from an image in
> which the prelude, every macro and the compiler are bytecode, and the
> compiled world gives the same answers as the interpreted one. That image was
> still *built* by the interpreter. This part is phase 2, in which the compiled
> compiler rebuilds itself, and the language grows from the minimum needed to
> run a compiler, which is tier 0, to the core a working Lisp needs, which is
> tier 1.
>
> **Status: this is a plan.** Like chapter 24, it is written before the work,
> and kept as written so that what actually happens can contradict it. The
> decisions marked as made were made while planning; the ones marked open are
> open, and each has an issue. #39 tracks the phase. The plan was built in
> chapters 35 to 71, steps A to AJ; where it went differently from what is
> written here, the chapter says so beside the plan.
>
> *Decided since, and recorded where the chapters that build them will say
> more:* packages (#41) are Lisp objects in the library, adopted after the
> build; we take the useful core of the package system, with one internal
> package, `QUOKKA`, and the `%` prefix kept. That moved the Lisp reader and
> printer to straight after packages in the order below.

## What self-hosting means

A compiler is **self-hosting** when it can compile its own source, so that the
system needs nothing outside itself to rebuild. Quokka's compiler can already
*compile* itself, as chapter 29 showed and chapter 32 used. What it has never
done is rebuild the system from inside a running image, with no interpreter
involved.

That is phase 2's gate, and the design states it precisely:

> *The compiled compiler rebuilds itself and the core library. Rebuilt compiler
> matches the first build byte for byte.*

Why "byte for byte", and why is that a test of anything? Follow the stages.
Stage 0 is the interpreted compiler: it compiles the compiler's source and
produces **C1**, which is `boot::build_image`, already built. C1, running on the
VM, compiles the same source and produces **C2**. C2 compiles it once more and
produces **C3**.

If C1 and C2 are identical, the compiled compiler and the interpreted one agree
on the largest and most demanding program either has seen, which is the
compiler itself. If C2 and C3 are identical, the compiler is a **fixpoint**:
compiling it with itself changes nothing, and it reproduces itself exactly.
GCC's own bootstrap does the same, building itself three times and comparing
the second and third results, and a difference fails the build.

There is a famous warning attached to this idea. In his 1984 Turing Award
lecture, *Reflections on Trusting Trust*, Ken Thompson showed that a compiler
can be made to insert a back door into anything it compiles, the compiler
itself included, so that the back door survives even when the compiler's source
is perfectly clean. A self-hosting compiler is only as trustworthy as the first
binary that compiled it. Quokka's answer is the one the design already gave:
the first compiler is not a binary at all, but the compiler's own source run by
an interpreter you can read, and the fixpoint compares against that.

## Why all of tier 1, and what that costs

Tier 1 is the design's name for the self-hosting core of Common Lisp:

> *All 25 special operators; `setf` expanders, packages; reader, printer,
> `eval`, `load`; sequences, basic `format`; double floats, bignums.*

The gate itself needs very little of it. The compiler is written in tier 0,
because rule 5 says so, and it never uses bignums or `format`. What the
fixpoint actually needs is a reader inside the image, to read the compiler's
source; a way to evaluate and load; and packages, for a reason given below.

So there was a choice: end phase 2 at the gate and let the rest of tier 1
arrive when something needed it, or make all of tier 1 part of phase 2. We
chose all of tier 1. The phase is much longer that way, and it means that when
phase 3 begins, the Lisp underneath it is a recognisable Common Lisp rather
than a compiler's working subset. Floats and bignums, the reader and the
printer in Lisp, `setf` expanders and `format` all land here.

## The constraint: 1,915 lines

When phase 2 began, rule 7 capped the Rust at 15,000 lines across every
crate, and phase 1 had left **1,915** of them, for phases 2, 3, 4, 5 and 6
together.

That was not a crisis, but it decided how tier 1 is built. Rule 1 already
says anything a user could want to change belongs in Lisp, above the
primitive table. With this little Rust left, the default for every tier-1
feature became Lisp, with no Rust at all: the reader, the printer, packages,
`format`, the sequence functions. Where Rust is unavoidable, as it is for a
new kind of binding record or the representation of a bignum or a float, the
step says so, and says how much.

The 1,915 lines ran out during this phase. When arrays (chapter 55) needed
more, we restated the fifteen thousand as a guide rather than a ceiling, to
be raised in `scripts/check-budget.sh` with the reason written beside it.
Arrays took it to 15,500, structures (chapter 61) to 15,537 and macro
environments (chapter 64) to 15,713, and after that nearly every step raised
it again, twenty-one times in all, until the number recorded how much Rust
there was instead of limiting it. On 25 Nov 2026 we dropped it (#89): a count
cannot tell code that earns its place from code that does not, and arguing
over one took attention away from building the system well. What keeps the
Rust small now is the rest of rule 7: Rust only below the primitive table,
each crate one thing, and clear code over clever code.
`scripts/check-test-placement.sh` prints each crate's size, as information
only. Chapter 4 tells the same story where the budget first appears. The
default stayed Lisp throughout, and most steps of this phase cost no Rust at
all.

## A third body of Lisp

Until now Quokka's Lisp came in two parts: the **prelude**, interpreted at
every boot and compiled into the image, and the **compiler**. Both are tier 0,
because the interpreter has to be able to run them.

Tier 1 cannot go into either, since that would put tier-1 features in front of
an interpreter that, by rule 5, understands only tier 0. So tier 1 becomes a
**library**, a third body of Lisp, loaded into the *compiled* world by the
image's own compiler after the build. The library may use tier-1 features
itself, because by the time it is loaded the compiler that reads it understands
them.

It follows that tier 1 is compiled only. The interpreter stays what #25 made
it, the evaluator that builds the first image and is then cold. A test file
that uses special variables or packages runs compiled and against SBCL but not
interpreted, so the differential harness will need a way to say so.

## Special variables first, by shallow binding

The first step surprised the plan: Quokka has **no special variables at all**.
Every `let` is lexical. A **special variable** is what Common Lisp calls a
dynamically scoped variable, conventionally written with asterisks, like
`*package*`, and its binding is visible to everything called while the binding
is in force, not only to the code written inside it:

```lisp
(defvar *depth* 0)
(defun show () *depth*)
(let ((*depth* 5)) (show))   ; => 5, because show runs inside the binding
(show)                       ; => 0, because the binding has ended
```

Packages need one, `*package*`, and so does every reader and printer control
variable. So special variables come first.

There are two classic ways to implement them, and the choice had to be made
with phase 3 in mind, because phase 3 brings threads, and with threads "visible
to everything called while the binding is in force" has to mean *in this thread
only*.

**Shallow binding** keeps the current value in the symbol. Binding a special
saves the old value somewhere and stores the new one, and ending the binding
puts the old value back, so reading is a single load. The cost comes with
threads: switching from one to another has to swap each thread's bindings out
and in. **Deep binding** keeps the bindings in a list belonging to the thread,
and reading a special searches that list. Switching threads then costs nothing,
and every read costs a search.

We chose shallow binding. Genera's processes worked this way, and in Quokka it
fits what already exists: the "somewhere" the old value is saved is an unwind
record on the stack, exactly like the ones `block`, `catch` and
`unwind-protect` push (chapter 27), so leaving a binding by a `throw` or an
error restores the old value through machinery that is already written and
tested. Henry Baker's *Shallow Binding in Lisp 1.5* (1978) is the classic
account of the trade.

The cost came due as predicted. With processes, a switch swapped every
binding in and out, and in phase 5 we measured it too slow and moved each
binding's value into a cell of the process that made it, as SBCL keeps its
threads' bindings; the record on the stack stayed. Chapter 35 ends with that
change, and chapter 105 tells it.

## Packages before the fixpoint

The design made one scheduling decision long before this chapter: packages
belong at the start of phase 2. The compiler's source is written; put it into
packages after the fixpoint has been established and every compiled function's
symbols change, so the fixpoint has to be established again. Packages therefore
come second, straight after the special variable they depend on, and before
anything is compared.

## The fixpoint early, then everywhere

The order that follows from all this puts the gate in the *middle* of the phase
rather than at its end:

| | step | needs |
| --- | --- | --- |
| A | special variables, by shallow binding | — |
| B | packages | A |
| C | the reader, in Lisp | B |
| D | `eval` and `load` | C |
| E | the image rebuilds itself | D |
| F | **the fixpoint**: C1 = C2 = C3 | E |
| G | the printer, in Lisp | B |
| H | `setf` expanders | — |
| I | `progv`, `load-time-value`, `symbol-macrolet` | A |
| J | sequences | H |
| K | basic `format` | G |
| L | bignums | — |
| M | double floats | L |
| N | the ansi-test harness, from early on | D |

The reason is that once the fixpoint holds, it can be checked on every change
for the rest of the phase. Every later step, the printer and bignums and
floats among them, must keep the compiler reproducing itself exactly, and a
standing test that strong is worth having for as much of the phase as possible.

One trap in this order is already visible. The fixpoint compiles the compiler
in the rebuilt world, and the rebuilt world will eventually have a tier-1 `setf`
with expanders. If that `setf` expands differently from the prelude's, the
compiler's source compiles to different code, and the fixpoint fails for a
reason that has nothing to do with correctness. The rebuild has to compile the
compiler in the environment its source was written for.

The order held, step for step, and the trap was real. Tier-1 `setf` arrived
as step H (chapter 43) and keeps the prelude's expansion for every place the
prelude already knows, for exactly this reason. What the plan did not foresee
was the length of the phase: it did not stop at N. Once the ansi-test harness
could measure tier 1 against the standard, the gaps it listed became steps O
to AJ, chapters 50 to 71, and phase 2 ended at AJ (chapter 71).

## The questions the plan left open

When this plan was written, six questions were open, each with an issue or
one to come when its step began. All six were settled as the steps reached
them, and this list gives each question as it was asked and where it was
answered.

- Packages (#41): which packages, how much of CL's package system, and how the
  bootstrap, which reads everything with the Rust reader, copes. Chapter 36
  answers it, as the note at the top of this chapter says: the useful core of
  the package system, in Lisp, adopted after the build.
- Streams (#42): the design puts them in tier 2, but `read`, the printer,
  `format` and `load` all reach for them. Minimal string and console streams in
  tier 1 was the leading option, and it is what we built (chapters 38 and 39).
- What the fixpoint compares: every compiled function, structurally, or the
  whole image byte for byte. The second is stronger and also depends on things
  that are not the compiler's business, such as the order objects were
  allocated in. The fixpoint compares both: every named function across three
  generations, and C2 against C3 as whole worlds. The worry about allocation
  order did not apply, because saving collects (chapter 42).
- Where a rebuilding image finds its source: on files, through host requests,
  or carried inside the image. It asks its host for the files, through the
  request protocol of chapter 31 (chapter 41).
- The ansi-test suite: its licence had to be checked before anything was
  vendored (rule 8), and its groups mapped onto tier 1. The licence is MIT,
  and tier 1 was first fourteen of its groups (chapter 49), fifteen once
  arrays came (chapter 55).
- Bignums and floats (#16, #17): decisions written long ago that this phase
  finally had to make. Bignums are chapter 47 and double floats chapter 48.

---

**References.** Thompson, *Reflections on Trusting Trust*, Communications of the
ACM 27(8), 1984 — the case against trusting a self-hosting compiler's first
binary. Baker, *Shallow Binding in Lisp 1.5*, Communications of the ACM 21(7),
1978 — shallow and deep binding, and how to move between them. The GCC
installation manual's section on building, for the stage-two/stage-three
comparison. Hart and Levin, MIT AI Memo 39 (1962), for the first compiler that
compiled itself (chapter 32).
