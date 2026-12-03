# A machine made of instructions

> *Where this fits.* Chapter 24 argued why to compile. It did not say what
> the result is. This chapter does: what a virtual machine is, what an
> instruction is made of, why the instructions push and pop a stack, and how
> a loop of about twenty lines runs them. By the end you will be able to read
> a compiled Lisp function instruction by instruction, from what
> `disassemble` prints.
>
> Nothing here assumes you have seen a machine instruction before. It assumes
> only Part II: the reader, the evaluator, environments and frames.
>
> *Status: built.* `docs/bytecode.md` is the specification this chapter
> explains, and `crates/quokka-vm/src/vm.rs` runs it. The specification's
> count of opcodes was wrong more than once while it was being implemented,
> and the count went from thirty-four through thirty-six, thirty-seven,
> thirty-eight and thirty-nine to forty, the number `there_are_forty_opcodes`
> pins; another test pins the depth the verifier computes for `fact`, the
> function this chapter prints.

## Start from what already works

Here is the thing the interpreter does, written out. When it meets this:

```lisp
(+ (* 2 3) 4)
```

the reader has already turned it into a tree of cons cells (chapter 8):

```
     (+ · )
      │   └── 4
      └── (* · )
           │   └── 3
           └── 2
```

and the evaluator walks that tree. At every node it asks a series of
questions, such as *is this a list? is the head a special operator? is it a
macro? no? then evaluate each argument and call it*, and those questions are
asked again every single time the expression runs.

Chapter 24's observation was that the answers never change. `*` is not going
to stop being a function call between one execution and the next. So the
answers can be worked out once and written down.

What they get written down as is a list of instructions. That is the whole
idea, and everything below is detail.

## What an instruction is

An instruction is a very small, very specific command: not "evaluate this
expression" but "push the number 2", or "call the function under the top two
values".

It has two parts. The **opcode**, short for *operation code*, says what to
do; it is just a number, with a name we give it for the sake of reading, so
that `47` might mean "push a constant" and we write it `CONST`. The
**operands**, zero or more, say what to do it to, so `CONST 3` means "push
constant number 3".

An instruction set is a list of the operations you are allowed to name, and a
program is a sequence of them.

One word needs a warning. This book already uses *immediate* for a tagged
value that needs no heap object, such as `nil`, `t` or a character (chapter
1). In machine-code writing it also means an operand that is the value itself
rather than a reference to it. Two unrelated meanings, one word. This chapter
says "a literal operand" for the second to keep them apart, and the
[glossary](../glossary.md) lists both.

## Why the instructions push and pop

Our instructions do not say where to put their results. There is a shared pile
of values, the **operand stack**, and every instruction takes its inputs off
the top and puts its output back on the top.

A *stack* here means what it means in ordinary speech: a pile where you add
and remove at one end. Put three plates down, and the first one you pick up
is the third one you put down. Adding is called **pushing**; removing is
**popping**.

So `(+ (* 2 3) 4)` becomes seven instructions, and the pile looks like this
as they run, with `#'+` standing for the function `+` itself:

```
                      the stack, bottom to top
                      ────────────────────────
  GFREF +             #'+
  GFREF *             #'+  #'*
  FIX 2               #'+  #'*  2
  FIX 3               #'+  #'*  2  3
  CALL 2              #'+  6                ← called * with 2 and 3
  FIX 4               #'+  6  4
  CALL 2              10                    ← called + with 6 and 4
```

`GFREF` pushes what is in a symbol's function cell, the global function of
that name. `FIX` pushes a small whole number written directly in the
instruction. `CALL n` pops `n` arguments and the function beneath them, calls
the function with them, and pushes what it returns. The function goes on the
stack first, before its arguments, so that `CALL` always finds it at the same
place: just under the `n` values it was told about.

Two things are worth noticing, because they are the reason for the design.
Nothing had to say where the result of `(* 2 3)` goes: it went on the stack,
and the next instruction that wanted a value found it there, with no
temporary variable, no register to allocate and no bookkeeping. And the shape
of the instructions matches the shape of the expression, because an
expression nests and a stack nests. `(* 2 3)` finished and left exactly one
value behind, which is what `(+ ... 4)` needed as its first argument. That
correspondence is why compiling to a stack machine is so much simpler than
compiling to anything else, and chapter 24's comparison with register
machines is the longer version of this paragraph.

### The nesting one level deeper

```lisp
(* (+ 1 2) (- 10 4))
```

```
  GFREF *             #'*
  GFREF +             #'*  #'+
  FIX 1               #'*  #'+  1
  FIX 2               #'*  #'+  1  2
  CALL 2              #'*  3
  GFREF -             #'*  3  #'-
  FIX 10              #'*  3  #'-  10
  FIX 4               #'*  3  #'-  10  4
  CALL 2              #'*  3  6
  CALL 2              18
```

The left-hand answer, `3`, waits on the pile while the right-hand side is
worked out on top of it, and the function `*` waits under both. Nobody wrote
code to make them wait. This is what people mean when they say a stack
machine is a natural fit for expressions.

The deepest the pile gets here is five values. The assembler works that
number out for every function and writes it down with the code. When a
function is entered, the machine makes room for that many values in one step,
growing the stack if it has to; a push still checks that there is room, which
is cheap once the room is there.

## Where the stack lives

In Quokka the operand stack is one growable vector in the heap, in the
register `Operands`, with a number kept beside the registers saying how deep
it is, the **stack pointer**.

That it is in the heap is rule 4 again. Chapter 2 established that no
execution state may live on Rust's own call stack, because the VM has to be
able to stop between instructions and hand control back to the browser. A
pile of values in a Rust `Vec` local to the interpreter loop would be exactly
the state we are forbidden to keep there. Putting it in the heap means it is
traced by the collector, saved by an image, and survives being stopped.

One detail earns a sentence, because it is a bug that would not have
announced itself. The collector traces every slot of a traced object. The
stack vector has slots above the stack pointer holding whatever was last
popped from them, so those dead values would be kept alive for ever. So a
pop clears the slot it empties, one store, and "trace every slot" stays true
without the collector having to know where the top of the stack is:

```rust
let v = self.mc.stack_get(sp - 1);
self.mc.stack_set(sp - 1, Value::NIL);
self.mc.set_sp(sp - 1);
```

## How the machine runs

A **program counter** holds the position of the next instruction, as an
offset in bytes from the start of the code. Running the program is a loop:

```
  loop {
      fetch the opcode byte at the program counter
      read however many operand bytes that opcode takes
      advance the program counter past them
      do the thing
  }
```

This is called **fetch–decode–execute**, and real processors are built around
the same three steps. It is worth saying plainly how small it is: the whole of
running compiled Lisp is that loop plus one arm per opcode, and most arms are
a few lines.

### Where the loop stops

It does not run to the end of the program. Rule 4 says the VM executes a
bounded number of steps and returns to its caller, so the loop has a budget
and returns when it runs out.

That works only because the program counter is kept with the heap's
registers, not in a variable of the Rust loop. Stopping is then just
returning, and starting again is reading the program counter back. The same
property makes an image resumable: everything needed to carry on is in the
heap, so it can be written to a file.

## Why the instructions are bytes

The instructions are stored as a run of bytes in a `Code` object, a heap
object whose contents the collector does *not* trace, because instruction
bytes are not references and following them would be a disaster (chapter 19
built that distinction for strings).

Each instruction is one opcode byte followed by however many operand bytes
that opcode takes, fixed per opcode, so `CONST` always takes two and `CALL`
always takes one. That matters, because it is a trap the design walked
around. If operand sizes could vary, so that small numbers took one byte and
large ones took four, then the distance a jump has to travel would depend on
the sizes of the instructions in between, and those sizes would depend on the
jump distances. An assembler then has to go round and round until the two
agree. The technique has a name, **branch relaxation**, and fixing the widths
per opcode means it never arises.

Chapter 24 has the argument for bytes over one fat word per instruction, and
the arithmetic: about 2.6 bytes an instruction, roughly three times smaller.

## A real function, start to finish

```lisp
(defun fact (n) (if (= n 0) 1 (* n (fact (- n 1)))))
```

This is what `(disassemble 'fact)` prints for it. The number on the left is
each instruction's offset in bytes, and what follows a `;` is the
disassembler's note:

```
FACT (N)  ; stack 6
     0  GFREF 0  ; =
     3  LREF 0 0
     6  FIX 0
     9  CALL 2
    11  JMP-NIL +6  ; -> 20
    14  FIX 1
    17  JMP +24  ; -> 44
    20  GFREF 1  ; *
    23  LREF 0 0
    26  GFREF 2  ; FACT
    29  GFREF 3  ; -
    32  LREF 0 0
    35  FIX 1
    38  CALL 2
    40  CALL 1
    42  TCALL 2
    44  RET
```

Seventeen instructions in forty-five bytes. Read it slowly once: every line
is one of the things the interpreter was deciding at run time, decided instead
by the compiler and written down.

The operand of `GFREF` is not the symbol but an index into the function's
*constants*, a vector of the objects its code refers to that the compiler
stores with the code; the disassembler prints the symbol beside it. `LREF 0 0`
is the subject of the next chapter. For now it means *the variable in the
innermost scope, first slot*: the compiler worked out where `n` lives and put
coordinates in the instruction, instead of leaving the name `n` to be
searched for.

The first line says the function needs a stack six deep. The `FIX 1` at
offset 35 reaches it: after it, `#'*`, `n`, `#'fact`, `#'-`, `n` and `1` are
all on the pile at once, waiting to be used from the top down.

### Jumps are how `if` survives

There is no `if` instruction. An `if` becomes a **jump**, an instruction that
changes the program counter instead of computing anything.

`JMP-NIL +6` pops a value and, if it is `nil`, moves the program counter six
bytes on from the end of the jump itself, to offset 20, where the `else`
branch begins. Otherwise it does nothing and the next instruction runs. The
`then` branch, `FIX 1`, ends with `JMP +24`, which skips over the `else`
branch to the `RET` at 44 that both branches share.

That is the whole of control flow. `when`, `unless`, `cond`, `and`, `or`,
`dolist` and `do` are macros that expand into `if` and `tagbody` (chapter 15),
and both of those become jumps. The structure visible in the source, the
nesting and indentation and blocks, does not exist down here at all. There is
one straight run of instructions and a program counter that sometimes moves
somewhere other than forward.

### `TCALL` and the call that is not in tail position

The last call is `TCALL 2`, not `CALL 2`. The multiplication is the last thing
`fact` does, so its result is `fact`'s result, and the machine can give the
multiplication `fact`'s own frame instead of pushing another one. That is a
*tail call* (chapter 10), and the compiler decides it here, from the shape of
the source, where the interpreter discovered it at run time.

The recursive call, at offset 40, is a plain `CALL 1`, because its result is
not `fact`'s result: it is still needed by the `*` waiting underneath it. That
is why `fact` written this way uses a frame for each level of recursion. A
function whose recursive call is the last thing it does looks different:

```lisp
(defun down (n) (if (= n 0) 'done (down (- n 1))))
```

```
    20  GFREF 2  ; DOWN
    23  GFREF 3  ; -
    26  LREF 0 0
    29  FIX 1
    32  CALL 2
    34  TCALL 1
    36  RET
```

Here the call to `down` is the `TCALL`, and however large `n` is, `down`
runs in one frame.

## What the compiler does and does not know

Every call in `fact` is compiled the same way. `=`, `*`, `-` and `fact`
itself are each reached by `GFREF`, which reads the symbol's function cell
when the instruction runs, and `CALL`, which calls whatever was found there.

For `fact` that is necessary, because somebody might redefine it:

```lisp
(defun fact (n) 'not-today)
```

and the next call must get the new one. That is ordinary Lisp and it must
keep working. Redefining `*` is not ordinary. CLHS 11.1.2.1.2 says the
consequences of redefining a function named by a symbol in the `COMMON-LISP`
package are undefined, which is the standard giving an implementation
permission to assume it will not happen. A compiler may therefore decide at
compile time which `*` a call means, and the machine has an instruction for
the result: `PRIM p, n` calls entry `p` of the primitive table, the table of
operations written in Rust, with the top `n` values, with no function cell
read and no check of what was found. `(* 2 3)` could be three instructions,
`FIX 2`, `FIX 3`, `PRIM 2, 2`, where it is now four.

Quokka's compiler does not do this yet, and its source says so where it
compiles a call:

```lisp
;;; GFREF reads the symbol's function cell at run time, so redefining `f`
;;; takes effect. That is right for a user's function and wasteful for `+`,
;;; which cannot be redefined without undefined consequences (CLHS 11.1.2.1.2)
;;; and could compile to a PRIM instruction instead. Not yet.
```

The reasons it has waited are worth knowing, because they are the kind a
compiler meets whenever it wants to change how it compiles ordinary calls.

1. The change would alter nearly every compiled function in the system, the
   compiler's own functions included. The fixpoint, our check that the
   compiler compiled by itself produces exactly the same code generation after
   generation (chapter 42), would have to be reached again with a compiler
   that compiles itself the new way. That is a change worth making on purpose
   and measuring, not one to slip in.
2. The `PRIM` instruction has fallen behind `CALL`. When `+` is called through
   `CALL` and its fast path for small integers fails, because the sum
   overflows or an argument is a bignum, the machine hands the call
   to the library's general arithmetic in Lisp, `%generic-+`. The `PRIM` arm
   has no such step, so `PRIM` on `+` would report an error where `CALL` goes
   on into bignums. Using `PRIM` means giving it that step first.
3. Nobody has measured what it would save. `CALL` already sends a primitive
   straight to the Rust function, as the next section shows, so the saving is
   a `GFREF` and the test `CALL` makes on what it found. The rule in this
   repository is to measure before rewriting.

## The two tables

Where, exactly, does a compiled program meet the Rust? There are two
numbered tables in the system, and they are unrelated.

| | what it is | how many | where |
| --- | --- | --- | --- |
| `Op` | the instructions the VM executes | 40 | `code.rs` |
| the primitive table | Rust functions Lisp can call | 187 on 4 Dec 2026 | `primitives.rs` |

Nothing in the first table is callable from Lisp. Nothing in the second is
executable by the VM. They are different layers, numbered separately.

### A primitive is a value

What joins them is that a primitive is also a value:

```rust
/// Make a primitive referring to entry `index` of the primitive table.
pub(crate) const fn primitive(index: u32) -> Value<'h> {
    Value(
        ((index as u64) << IMM_PAYLOAD_SHIFT) | SUBTAG_PRIMITIVE | TAG_IMMEDIATE,
        PhantomData,
    )
}
```

It is an immediate value (chapter 1) carrying the table's index in its
payload. That is why a symbol's function cell can hold one, why `#'car` is a
thing you can pass around, and why `(disassemble '+)` has no instructions to
show and says only `; + is a primitive, written in Rust`. When `GFREF +`
runs, what it pushes is this value, and when `CALL` finds one under its
arguments it takes the index back out and goes to the table:

```rust
if let Some(index) = callee.as_primitive() {
    ...
    return match primitives::call_slice(self.mc, index, args) {
        Ok(v) => { ... }
        Err(e) => match self.fallback(index, args, &e) {
            Some(generic) => self.call_value(generic, args, tail),
            None => self.fail_with(e, Culprit::Call(index, args.to_vec())),
        },
    };
}
```

That is the door every compiled program uses into Rust. The `fallback` is
the step the previous section described: when an arithmetic primitive's fast
path cannot answer, the call is made again to the Lisp function that can.

The other door, `PRIM`, is in the machine and in the verifier, and the tests
use it, but the compiler emits it nowhere. Its arm in the VM is short:

```rust
Op::Prim => {
    let args = self.pop_n(decoded.b as usize);
    let index = decoded.a as u32;
    ...
    match primitives::call_slice(self.mc, index, &args) {
        Ok(v) => self.push_fresh(v),
        Err(e) => return self.fail(e),
    }
}
```

Pop `n` values, hand them and an index to `primitives::call_slice`, push what
comes back. `(+ 2 3)` would be `PRIM 0, 2`, because `+` is entry 0.

### How a primitive is found

`call_slice` uses the index to find the row, checks the number of arguments
against it, and then dispatches on the row's first column:

```rust
// No catch-all, on purpose: a row added to the table without an arm here
// is a compile error rather than a surprise at run time.
match prim {
    Prim::Add => {
        fold(name, args, 0, |a, b| a.checked_add(b)).or_else(|e| doubles(mc, Op::Add, args, e))
    }
    ...
```

`prim` is a Rust `enum`, `Prim`, with one variant for each row. The Rust
compiler turns a `match` on an enum like this into a jump through a table, so
finding the code for a primitive costs nothing that grows with the size of
the table.

It began differently. The table first held a name and an arity and nothing
else, and `call_slice` matched on the name: `"+" => ...`, `"*" => ...`, a
string comparison after an index lookup that had already identified the row.
While the only caller was the tree-walking interpreter the waste was lost in
the noise; with a bytecode VM in front of it, it was the most obviously
wasteful thing on the path. We first wrote it down as a wart, with a function
pointer in each row as the proposed fix. What we built instead was the enum,
which costs no more at run time than a pointer would and buys something a
pointer does not: because the `match` has no catch-all, a row added to the
table without an arm beside it is a compile error. It is the same instinct as
the type-number line in chapter 19, applied to a different list somebody
would otherwise forget to add to.

### The third layer, which is most of the language

Neither table holds `length`, `member`, `reverse` or `defstruct`. Those are in
Lisp: the prelude, `lisp/prelude.lisp`, has 77 definitions, and the library
above it many more, compiled to instructions like anything else. So
`(length v)` on a vector goes:

```
      (length v)         Lisp         a compiled function
           │
           ▼
  (%sequence-length v)   primitive    GFREF, LREF, CALL 1
           │
           ▼
      header.slots       Rust
```

and on a list no primitive does the counting. The prelude walks the conses
itself, calling the primitives `cdr` and `+` on the way, and only the vector
case asks Rust for the length:

```lisp
(defun length (sequence)
  (cond ((null sequence) 0)
        ((consp sequence)
         (labels ((walk (rest n)
                    (if (endp rest) n (walk (cdr rest) (+ n 1)))))
           (walk sequence 0)))
        (t (%sequence-length sequence))))
```

That is rule 1, Rust below the primitive table and Lisp above it, at the
granularity of a single `cond`.

Three layers, and only the middle one is a table of Rust functions. The
primitive table is the only door from Lisp into the host, and it has a
hundred and eighty-seven entries because everything else was built above it.

Special operators are in neither table. `if` is jumps, `let` is a `BIND`,
`block` is a record on the stack, so the VM implements them as instructions
and `primitives.rs` has never heard of them. Common Lisp has twenty-five
special operators, all of which Quokka has (chapter 44), and the twenty-five
and the hundred and eighty-seven are not comparable numbers: the first is a
claim about the language, and the second a claim about the implementation.

## Three operators that compile to nothing

The last thing worth seeing before the next chapter is the clearest sign that
a compiler is a different kind of thing from a faster interpreter.

| | |
| --- | --- |
| `the`, `locally` | compile their body and contribute no instructions of their own |
| `eval-when` | decides, at compile time, whether there is a body to compile at all |
| `macrolet` | vanishes entirely |

In the interpreter, `macrolet` is a scope that exists while the program runs.
Chapter 23 told how little it cost to add there: `eval_flet` binds a macro
object in the function namespace, and every call inside the body looks
through that scope as it is evaluated, every time it is evaluated. In the
compiler it is not implemented so much as finished with: the expander runs
while compiling, the call it expands is compiled in its place, and no
instruction is ever emitted that knows a `macrolet` was there.

An interpreter has to carry every feature of the language with it at run time.
A compiler gets to spend features at compile time and hand the machine
something smaller.

## What the two machines share

Most of this chapter has been about difference, which invites a conclusion
that is mostly wrong:

> *The bytecode VM is a separate thing that works in a completely different
> way from the tree-walking interpreter.*

It is a different machine. It is not a different world. Almost everything
underneath both of them is the same code, and the line between what is shared
and what is not is sharp enough to name.

| shared, one copy | each has its own |
| --- | --- |
| the heap, and the collector that moves things in it | the stack of frames |
| tagged values: fixnums, conses, symbols | the operand stack |
| symbols and the obarray | the program counter, or the `Control` register standing in for one |
| the reader and the printer | how the next thing to do is decided |
| the primitive table: both call `+` the same way | |
| the layout of an environment | |
| matching arguments to a lambda list | |

They share mechanism and keep their own state.

That is also what chapter 24's decision was about, although it did not say
so in these words. "One evaluator at a time" forbids an interpreted frame
underneath a compiled one, an unwind crossing from one machine's frames into
the other's, a scope held in two representations at once. All of those are
state. None of them is a Rust function that takes a heap and some values and
returns an answer. If sharing mechanism were the problem, the two would need
separate heaps.

### The one that looks like a contradiction

The last row of that table is the one that raises an eyebrow.

Chapter 18 showed that a lambda list is rewritten when a closure is made, so
that default forms become a `let*` around the body and nothing has to be
evaluated while arguments are being bound. What survives the rewrite still
looks like this, though:

```lisp
(kind &optional (colour) &key (:sides sides))
```

and matching arguments against that is unavoidably a run-time job. Which
keyword turns up is not something a compiler can know:

```lisp
(describe-shape 'square :sides 4)
(describe-shape 'square)
```

Two calls, the same compiled function, different work to do on arrival. So the
callee has to decide at call time which name gets which value, and that
decision is identical for a function the interpreter is applying and one the
VM is calling. Same lambda lists, same rules.

Common Lisp's rules here are fiddly in ways the standard is specific about:
the leftmost occurrence of a keyword wins, an unknown keyword is an error
unless `&allow-other-keys` was declared, and a parameter with no argument gets
the unsupplied marker rather than `nil`, so that `(f)` and `(f nil)` can
differ. Writing that twice is two chances to get one of those subtly
different, and rule 6 says both have to match SBCL.

So there is one copy, in `lambda_list.rs`, and its signature shows that it
is not a back door from one machine into the other:

```rust
pub fn bind<'h>(
    mc: &mut Mutation<'h>,
    params: Value<'h>,
    arguments: Value<'h>,
) -> Result<(Vec<Value<'h>>, Vec<Value<'h>>), EvalError> {
    ...
}
```

No machine. No stack, no frames, no program counter. A heap, a lambda list, and
some arguments. Whichever machine is running calls it, at a time when the other
is not running at all.

### What sharing costs, and how it was paid

Sharing is not free, and the shape of the cost here recurs.

The shared binder takes its arguments as a list, because that is what the
interpreter has: it collected them one at a time into a chain of cons cells. A
compiled call does not have a list. It has the arguments in a row on the
operand stack. Using the shared binder would mean consing them up only for the
binder to walk back down, which is an allocation per argument in every call,
and one of the costs compiling was supposed to remove.

We did not write a second binder. The VM takes the common case itself and
falls through to the shared one for the rest:

```rust
if let Some(names) = self.all_required(params) {
    if names.len() != args.len() {
        return Err(EvalError::WrongArgumentCount {
            name: "a compiled function",
            wanted: names.len(),
            got: args.len(),
        });
    }
    return Ok(env::make(self.mc, parent, env::VARIABLE, &names, args));
}
let mut list = Value::NIL;
for v in args.iter().rev() {
    list = self.mc.cons(*v, list);
}
let (names, values) = crate::lambda_list::bind(self.mc, params, list)?;
```

A lambda list of required parameters only, the overwhelmingly common shape,
binds with no list at all; `&optional`, `&rest` or `&key` builds the list and
uses the shared binder. The same move had already been made one layer down:
`primitives::call` took a list, so it was split into a thin wrapper over
`call_slice`, which takes a row. Both times the question was the same, *the
shared code speaks the interpreter's language; does the VM translate, or
duplicate?*, and both times we narrowed the shared part instead of cloning
it.

### Could we ship only one of them?

Once the sharing was clear, a question followed: does the browser need the
interpreter at all? It loads an image, a heap with everything already
compiled in it, and runs the VM. The interpreter exists to build an image
from source with nothing but `cargo`, which is a thing you do on a
development machine, not in a tab.

The interpreter lives in its own crate now, `quokka-bootstrap`, with the Rust
reader and the cold build, and the machine's crate, `quokka-vm`, cannot even
name it (#29). The browser carries none of it: the page fetches a world built
natively and runs it (#84).

The obvious argument for that was size, and when we measured it, it was the
weak one. The whole compiled WebAssembly module was then 190,976 bytes, and
taking the interpreter out would have saved a few tens of kilobytes after
compression, against an image measured in megabytes.

The strong argument was a different one. "One evaluator at a time" was a rule
in prose. A build that does not contain the interpreter cannot break it: any
dependency on interpretation that crept in shows up as a build error at the
moment it is introduced, instead of as a silent fallback that works until the
day it matters.

There was a precondition, and it was the kind that is cheap early and
expensive later. `vm.rs` began:

```rust
use crate::eval::{closure, env, EvalError};
```

Those three were not the interpreter. `closure` is what a function object
looks like, `env` is what a scope looks like, `EvalError` is what going wrong
looks like: shared mechanism, every one of them, living in `eval.rs` because
that was where they were first needed. While they lived there, building
without the interpreter was a refactor.

We did it in phase 2, as a separate crate rather than a feature flag that
switched the interpreter off. The unease was about legibility: a feature that
is on by default still leaves the interpreter in the VM's source tree, where a
reader has to work out which parts of it the machine uses. The four shared
layouts moved first, into `closure.rs`, `env.rs`, `error.rs` and
`special.rs`. Then `quokka-bootstrap` took the interpreter, the Rust reader
and the cold build. We expected to pay in items made public so that the
interpreter could reach them, and the measured cost was none: everything it
used was already public. The real work was the tests. A unit test inside
`quokka-vm` cannot use a crate that depends on `quokka-vm`, so the tests that
used the interpreter to set up their cases (saving a computation in mid-air,
host requests, lambda lists) became integration tests of the bootstrap crate.
For a while after that the browser's dev console still ran the interpreter,
until it was given a world to load instead (#84).

---

**References.** `docs/bytecode.md` in this repository is the specification,
all forty opcodes with their operand widths, which this chapter explains
rather than repeats. Queinnec, *Lisp in Small Pieces*, chapter 7, builds a
bytecode machine for Scheme in the same order used here. Goldberg and Robson,
*Smalltalk-80: The Language and Its Implementation* (1983), the "Blue Book",
part four, is the classic description of a stack-based bytecode VM and is
still the most readable. For the fetch–decode–execute loop as hardware does
it, Patterson & Hennessy, *Computer Organization and Design*, chapter 4.
