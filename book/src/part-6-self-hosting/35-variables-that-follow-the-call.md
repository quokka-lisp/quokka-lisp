# Variables that follow the call

> **Where this fits.** Chapter 34 planned phase 2 and found that Quokka had no
> special variables at all: every `let` lexical, no `defvar`, although
> packages, the reader and the printer all need them. This chapter adds them,
> by the shallow binding chapter 34 chose, and lays down two things the rest of
> the phase will use: the **tier-1 library**, and the **tier-1 leg** of the
> differential tests. The binding record and the instruction it built still
> stand; where the value lives changed in phase 5, and the last section tells
> how.

*Status: done, issue #40, step A of phase 2. Since #175 (chapter 105) a
binding's value lives in a cell of the process that made it, not in the
symbol.*

## What a special variable is

Every variable Quokka had until now was **lexical**: a name refers to the
nearest binding *written around it in the source*. Look at the text, and you
know which binding you get.

A **special variable** works differently. A binding of it is visible to
everything that runs *while the binding is in force*, including functions
written somewhere else entirely, which have no idea it exists:

```lisp
(defvar *depth* 0)
(defun show-depth () *depth*)

(show-depth)                     ; => 0
(let ((*depth* 5)) (show-depth)) ; => 5 — show-depth sees the binding
(show-depth)                     ; => 0 — and the binding has ended
```

`show-depth` is written outside the `let`. Lexically it could only ever see the
global `*depth*`. It sees 5 because the binding is in force while it runs.
Other languages call this **dynamic scope**. Common Lisp keeps it for a small
number of variables, marked with `defvar` or `defparameter` and named, by a
strong convention, with asterisks.

Why have them at all? Because some settings are naturally "for the duration of
this": print numbers in base 16 *while this runs*, read symbols into this
package *while this file loads*, send output here *while this function writes*.
Passing such a setting as an argument through every function in between would
be noise, and a special variable lets the one place that cares set it, and the
one place that uses it read it.

## Shallow binding, and the record that makes it easy

Chapter 34 chose **shallow binding**, which kept the current value in the
symbol's value cell, where a global variable's value already lived. So reading
a special variable needed nothing new at all. It was already `GREF`, one load
from the symbol, and assigning it was already `GSET`.

Only *binding* was new, and it had to answer one question: when the binding
ends, how does the old value come back?

The answer was already in the machine. Chapter 27 built **unwind records**,
seven slots on the operand stack, for `block`, `catch`, `unwind-protect` and
`handler-case`. A record is pushed when the form begins and dropped when it
ends, and it is dropped whichever way the form ends: by `UNMARK` at the bottom,
or by the unwinder passing it on the way to a `throw`'s catch or an error's
handler.

That is exactly the guarantee a binding needs. So binding a special variable
pushes one more kind of record, holding the symbol and the value it had before,
and stores the new value. The instruction is `DBIND`, Quokka's thirty-ninth; it
finds its symbol among the function's constants and hands it to one small
function, which as first written was this (the code of that step; today's,
in `crates/quokka-vm/src/vm.rs`, is in the last section, *Where the value
lives now*):

<!-- historical -->
```rust
fn bind_special(&mut self, symbol: Value<'h>, value: Value<'h>) {
    let old = self.mc.slot(symbol, crate::heap::symbol::VALUE);
    self.push_mark(mark::SPECIAL, symbol, 0);
    let at = self.mc.mp();
    let stack = self.mc.register(Register::Operands);
    self.mc.set_slot(stack, at + mark::SAVED, old);
    self.mc.set_slot(symbol, crate::heap::symbol::VALUE, value);
}
```

And every way of dropping a record checks whether it is a binding:

<!-- historical -->
```rust
fn restore_binding(&mut self, at: usize) {
    if self.mark_slot(at, mark::KIND).as_fixnum() == Some(mark::SPECIAL) {
        let symbol = self.mark_slot(at, mark::DATUM);
        let old = self.mark_slot(at, mark::SAVED);
        self.mc.set_slot(symbol, crate::heap::symbol::VALUE, old);
    }
}
```

`UNMARK` calls it. The unwinder calls it for every record it passes. That is
the whole of the restoring: a `throw` out of a binding, a `return-from` through
one, an error caught outside one, a `go` out of one, all of them were already
dropping records, and now they put a value back as they do.

`bind_special` is a function of its own rather than the body of the
instruction because chapter 44's `progv` needed a second way in.
`DBIND-SYMBOL`, the fortieth instruction, takes its symbol off the stack
instead of from the constants, and binds through the same function. The two
blocks above are as first written; the last section shows them as they are
now.

### The ways out nobody takes

There is a fifth way for a binding to end, and it is the one that is easy to
miss: the computation simply *stops*. An error nothing catches halts the
machine, and a computation that runs out of budget is abandoned by whoever was
driving it. Neither drops any records, since they are just left there, so a
special variable bound at that moment would stay rebound for ever, because the
only things that restore it are the ways out the machine never took.

So halting on an uncaught error now walks the remaining records and restores
every binding, and so does starting a new computation over an abandoned one.
Two tests pin it, one for each.

## What the compiler decides

The machine knows how to bind. The compiler has to know *when*, which is to say
which bindings in the source are dynamic.

The rule is Common Lisp's: once a symbol has been proclaimed special by
`defvar` or `defparameter`, **every** binding of it is dynamic wherever it
appears, in a `let`, a `let*` or a function's parameter list. So the compiler
keeps a table of proclaimed symbols and consults it each time it compiles a
binding. The table lives in the compiler, in Lisp, because the compiler is the
only thing that asks, which also means it cost no Rust.

`let*` is simple, because it binds one variable at a time anyway: a special
gets a `DBIND`, and an `UNMARK` after everything that follows it.

`let` is subtler, because of what `let` *means*: every initial value is
computed before any variable is bound. That matters as soon as a special is
involved.

```lisp
(let ((*depth* 50)
      (x *depth*))   ; this *depth* is the outer one — 0, not 50
  x)                 ; => 0
```

So the compiler binds all the values lexically first, exactly as a plain `let`
does, but gives each special a hidden name nothing can refer to, and only then
copies those values into their symbols with `DBIND`. References to the special
in the body find no lexical binding of that name, and reach the variable
through its symbol, as they must.

A function parameter that names a special, as in `(defun with-depth (*depth*)
...)`, works the same way: the call binds the argument lexically, under a hidden
name, and the function's first instructions bind it dynamically.

Two consequences fall out. A body inside a dynamic binding is **not in tail
position**, because the binding has to be undone after it, so a call there
cannot reuse the frame. And a `go` out of a dynamic binding cannot be chapter
28's one-step `JMP-TAG`, because the innermost record is the binding rather
than the tagbody, so it uses `GO` and the unwinder, which restores the binding
on the way. The verifier enforces the second: a `JMP-TAG` with a binding on top
is refused before anything runs.

## The first file of the library

`defvar` and `defparameter` are macros, and they are the first code in the
**tier-1 library** chapter 34 described: `lisp/library/`, a third body of Lisp,
loaded into the compiled world by the image's own compiler after the build. Not
the prelude, which is interpreted at boot and must stay tier 0, and not the
compiler. The interpreter never sees it.

```lisp
(defmacro defvar (name &optional (value nil value-p) documentation)
  (%proclaim-special name)
  (if value-p
      `(progn (%proclaim-special ',name)
              (if (boundp ',name) nil (setq ,name ,value))
              ,@(%documentation-form name documentation)
              ',name)
      `(progn (%proclaim-special ',name) ',name)))
```

Two details deserve a sentence each. `defvar` assigns only if the variable has
no value yet, so that loading a file twice does not reset a variable a running
program is using, while `defparameter` always assigns, because a parameter is
something the file means to set. And the proclamation happens twice: once when
the macro is *expanded*, which is during compilation, so that a binding
compiled later in the same top-level form is already special, and once when the
expansion runs.

The line with `%documentation-form` came later (#204). When the definition
runs it puts a documentation string, if there is one, on the symbol's
property list, where `documentation` finds it. As this step wrote it the
macro ignored the string.

`boundp`, `symbol-value` and `set` came with it, as three small primitives.
They are the only Rust in this chapter besides the record and the instruction,
and they could not be Lisp: each reads or writes a symbol's value cell *named
at run time*, and no instruction can do that, since `GREF` names its symbol in
the code. All three are Common Lisp functions in their own right.

The whole step cost 161 lines of Rust, out of the 1,915 that phase 1 had
left in what was then a line budget for the Rust (chapter 34).

## The tier-1 leg

The test is a new kind of differential file. `specials.lisp` cannot run in the
interpreter, which knows nothing of special variables and never will, so it has
two legs rather than three: compiled Quokka, and SBCL. Its baseline came from
SBCL itself, through the same `oracle.lisp` the SBCL leg uses, because there
was no interpreted run to take it from.

Every way out restores, nested bindings unwind innermost first, a closure
captures lexical variables but never a dynamic binding, and `let` evaluates its
initial values before binding. Forty-one forms, and compiled Quokka agreed with
SBCL on every one on the first run.

## What was not here, and what came of it

Three things were left out of this step. Local special declarations,
`(declare (special x))`, which make one binding dynamic without proclaiming
the symbol everywhere, waited for declarations: `declare` is a prelude macro
that expands to nil, and the compiler reads `special` declarations in `let`,
`let*`, `lambda` and `locally` as a compile-time scope of their own (chapter
50). `progv`, which binds a list of symbols computed at run time, is chapter
44, and it pushes the same records.

The third was threads. With shallow binding a thread switch must swap each
thread's bindings out and in, and we called that phase 3's cost, chosen
knowingly. Phase 3 paid it (chapter 91): a switch swapped every binding of
the leaving process out and every binding of the arriving one in, walking
both stacks in one step. Measured in phase 5, a thread beside a computation
ten thousand bindings deep made it five times slower, and at a hundred
thousand a single switch took several milliseconds inside one step, which
rule 9 forbids (`docs/processes.md` has the table). So we moved the value,
as SBCL does for its threads (#175, chapter 105).

## Where the value lives now

A special variable has one **global value**, in its symbol's value cell, and
in every process that has bound it, a **value cell of that process's own**.
A symbol that has ever been bound dynamically gets an index, the same in
every process; each process has a bindings vector with a cell for each
index, held by a register for the running process and saved with it when it
is switched out. A cell holds the process's own value, or a marker,
`NO_CELL`, when the process has no binding of the symbol and sees the global
value.

Reading a special variable is one indirection more than it was: the
symbol's index, the running process's cell, and only if that is empty the
symbol's own value. `GREF` reads through `binding::value`. A switch
exchanges one register and walks nothing.

The record and `DBIND` stood. Binding still pushes a record holding the old
value, and every way of dropping a record still puts it back. What changed is
what is saved and where the new value goes:

```rust
fn bind_special(&mut self, symbol: Value<'h>, value: Value<'h>) -> Result<(), EvalError> {
    crate::binding::make_room(self.mc, symbol)?;
    self.push_mark(mark::SPECIAL, symbol, 0);
    let old = crate::binding::bind(self.mc, symbol, value)?;
    let at = self.mc.mp();
    self.mc.stack_set(at + mark::SAVED, old);
    Ok(())
}
```

`binding::bind` writes the process's cell and returns what was in it, which
may be `NO_CELL`; the record keeps that. The first binding of a symbol in a
process may have to grow its bindings vector, so `make_room` does that
before the record is pushed (#244). Dropping the record puts the old content
back:

```rust
fn restore_binding(&mut self, at: usize) {
    if self.mark_slot(at, mark::KIND).as_fixnum() == Some(mark::SPECIAL) {
        let symbol = self.mark_slot(at, mark::DATUM);
        let old = self.mark_slot(at, mark::SAVED);
        crate::binding::unbind(self.mc, symbol, old);
    }
}
```

So the symbol's value cell, `symbol::VALUE` in the machine, now holds only
the global value. Anything in Rust that reads or writes a special variable
goes through `binding::value`, `set`, `bind` and `unbind`, never through the
symbol's slot, or it sees the global value where a process has its own.

Strict shallow binding made a switch cost as much as the bindings open. This
makes a reference cost one slot read more, and the first binding of a symbol
in a process the growing of a vector. We rejected *deep binding*,
which searches a list of bindings at every reference, and a smaller change
that would have walked only the binding records at a switch, which still
grows with the bindings open.

---

**References.** CLHS 3.1.2.1.1.2, *Dynamic Variables*, for the rules. Baker,
*Shallow Binding in Lisp 1.5* (CACM, 1978), for shallow and deep binding and
how a system can move between them.
