# Text becomes structure

> *Where this fits.* Part I built a place to put things, and this is the first
> chapter that puts something in it. The **reader** turns what you type into
> objects in the heap, and in Lisp that job is unusually small: four hundred
> lines, no grammar, no precedence, and no second representation of anything.
> Understanding why it is so small is what makes sense of macros later, and of
> why the evaluator can consume exactly what the reader produces.

In most languages this part is called a *parser*, and it is where a great deal
of a compiler's complexity lives. It has to know that `*` binds tighter than
`+`, that `if` is a statement and `x + 1` is an expression and the two are
different kinds of thing, that a declaration looks like a call until you reach
the end of it. The output is a *parse tree*: an internal structure, made of
types that exist only inside the compiler, that your program can never touch.

The Lisp reader does none of that.

## One structure, not two

```lisp
(* 6 7)
```

This is not syntax for multiplication. It is a **list** of three things: the
symbol `*`, the number 6, the number 7, precisely the same kind of list you
would get by writing out a list of data.

So the reader's job is to read a `(`, read things until it reaches a `)`, and
make a list of them. That is nearly all of it. There is no precedence to resolve
because there are no operators, and no statement grammar because there are no
statements. `if` is not special to the reader; it is a symbol, like `*`, and
discovering that it means something particular is the evaluator's problem,
several chapters away.

The decision to represent everything as a list has three consequences:

1. The reader stays small. Four hundred lines, most of it characters and
   strings and error messages.
2. There is one representation rather than two. The reader produces cons
   cells and the evaluator consumes cons cells, so there are no parse-tree
   types, no conversion layer, and no second version of every structure.
3. Programs can build programs. Since code is data, a Lisp program can
   construct a list and have it evaluated as code with no more ceremony than
   building a list. That is what macros are, and the reason Lisp systems can
   extend their own language.

Here is `(* 6 7)` after reading, in the heap from chapter 5:

```text
 index    0     1     2     3     4     5
        ┌─────┬─────┬─────┬─────┬─────┬─────┐
        │ →*  │ →2  │  6  │ →4  │  7  │ nil │
        └─────┴─────┴─────┴─────┴─────┴─────┘
        └── cons ────┘└── cons ────┘└── cons ────┘
```

Three cons cells. The first holds a reference to the symbol `*`, and the rest
hold the numbers. Nothing here knows it is code.

## Symbols have to be shared

A symbol is a named thing: `*`, `fact`, `my-variable`. The obvious
implementation is an object holding its name, and the obvious implementation is
wrong in one specific way.

If every occurrence of `foo` made a *new* symbol object, then two occurrences of
`foo` would be different objects. Looking up a variable would mean comparing
strings, every time, everywhere. Worse, `eq`, Lisp's "is this the same object?",
would be false for two `foo`s, which breaks the thing programs most rely on
symbols for.

So symbols are **interned**: the reader keeps a table of every symbol it has
made, and reading a name that is already there returns the existing object. The
table has a traditional name, the **obarray**, from "object array", a 1960s MIT
detail that stuck.

The obarray is a list of every symbol, and `intern` finds a name through an
index kept beside it (`crates/quokka-vm/src/heap.rs`):

```rust
fn intern_in(&mut self, name: &str, home: i64) -> Value<'h> {
    if let Some(symbol) = self.find_system_symbol(name, home == home::KEYWORD) {
        return symbol;
    }
    let symbol = self.new_symbol(name);
    ...
    let entry = self.cons(symbol, Value::from_bits(self.storage.obarray));
    self.storage.obarray = entry.bits();
    self.index_symbol(symbol);
    symbol
}
```

`find_system_symbol` hashes the name, picks one of the index's buckets, and
compares the name against the few symbols in that bucket. This is **separate
chaining**, the hash table of every algorithms textbook: a vector of short
lists, one per hash value. A name that is not there costs a hash and a handful
of comparisons, however many symbols the world has.

### The list it was first

When this chapter was written there was no index. The obarray was the list,
and interning walked it. This is the code of that step; today's is
`intern_in` above, in `heap.rs`:

<!-- historical -->
```rust
pub fn intern(&mut self, name: &str) -> Value<'h> {
    let mut cursor = Value::from_bits(self.storage.obarray);
    while !cursor.is_nil() {
        let symbol = self.car(cursor);
        if self.string_is(self.slot(symbol, symbol::NAME), name) {
            return symbol;
        }
        cursor = self.cdr(cursor);
    }
    // not found: make it, and put it at the front of the list
}
```

That is O(n) in the number of symbols, and it was deliberate. A hash table was
the right answer eventually, and the right time to write it was when something
measured that it mattered, rather than then, when the alternative was five
lines anyone could read. What made it safe to defer was that nothing outside
this function knew. It was the opposite of the rooting decision in chapter 4:
contained, so it could wait.

It waited until the review of November 2026 (#102). By then the Lisp reader of
chapter 38 asked for every keyword it met, and each new symbol walked the whole
list to find it was not there, every symbol in the world inside one step of the
machine, which rule 9 says must be short. An earlier measurement (#16) had
found the walk costing 50 µs a call for a symbol the machine looked up on
every call with an optional parameter, and that one had been given a cache of
its own. So the index arrived, and as this chapter had said, it went into the
heap module beside `intern` and nothing that calls `intern` changed. The list
stayed. It is still what an image saves and what the library adopts into
packages (chapter 36). The index is a cache of it, dropped before an image is
saved and rebuilt from the list the first time a loaded world needs it, so the
image format did not change. Each bucket keeps its symbols newest first, the
order the list had, because a symbol that lost its home stays in the table
beside the one made to replace it, and the newer has to win.

### A symbol's seven slots

Common Lisp gives a symbol a name, a value, a function and a property list.
All four are here, and three more that the machine needs: `SPECIAL`, which
marks a special operator for the evaluator (chapter 9); `HOME`, which says
where the symbol belongs, a small integer for the two namespaces of the first
system, ordinary symbols and keywords, and a package since chapter 36; and
`CELL`, which says where each process keeps its own value of the symbol as a
special variable (chapter 105). When this chapter was written a symbol had
the four. One detail of making one matters:

```rust
self.set_slot(s, symbol::VALUE, Value::UNBOUND);
self.set_slot(s, symbol::FUNCTION, Value::UNBOUND);
```

Not `nil` but **unbound**, the marker from chapter 1 that no value can be
mistaken for. The difference is the difference between "this variable holds
nothing" and "this variable does not exist", and Lisp cares: reading an
undefined variable must signal an error, not quietly return the empty list.

That a symbol has a value *and* a function, separately, is what makes Common
Lisp a **Lisp-2**. `(list list)` is legal, where the first `list` is the
function and the second is whatever the variable holds. Scheme, a Lisp-1, has
one slot and forbids it.

## The `nil` problem, arriving on schedule

Chapter 1 left a question open. `nil` was implemented as an immediate, a fixed
bit pattern, but Common Lisp says `nil` *is a symbol*, with a name, a package
and a settable property list. When this chapter was written, that bit in the
reader, exactly as predicted. This is how `intern` began, the code of that
step; today's is at the end of this section:

<!-- historical -->
```rust
pub fn intern(&mut self, name: &str) -> Value<'h> {
    if name.eq_ignore_ascii_case("nil") {
        return Value::NIL;
    }
    if name.eq_ignore_ascii_case("t") {
        return Value::T;
    }
    // ...
```

Those were two special cases, in the one function that should not need them.
And they had a consequence that is wrong by the standard: `is_symbol(nil)`
answered no, so `(symbolp nil)` would have been false where SBCL says true.

We wrote that down rather than hiding it, the code said so where someone would
read it, and we left the decision open until there was an evaluator to measure
the cost against. It was settled three chapters later, and the argument for
changing it won. [The trouble with nil](11-the-trouble-with-nil.md) tells how.
`nil` and `t` are ordinary symbols, living in the part of the heap the
collector never moves and interned at bootstrap like any others, so `intern`
has no special case at all:

```rust
/// `nil` and `t` need no special case: they are ordinary symbols living in
/// the static area, interned at bootstrap like any other.
pub fn intern(&mut self, name: &str) -> Value<'h> {
    self.intern_in(name, home::CURRENT)
}
```

and `(symbolp nil)` is true.

## Strings, wastefully

A string the reader made was first a heap object whose slots are characters,
one Unicode scalar per 64-bit word. That wastes most of every word, a byte's
worth of information in eight bytes. It was deliberate, and the reasoning was
the same as the obarray's: indexing a character is O(1), the code is five
lines, and nothing outside depends on the layout. Packing several characters
per word, or storing UTF-8 and dealing with variable-width indexing, was a real
optimisation available at any point, and nobody had measured a need for it.

Being deliberately wasteful is a defensible position when the waste is contained
and the alternative costs clarity. The trick is writing down *that* it is
deliberate, so the next reader knows it is a decision rather than an oversight.
Because we did, and because only two functions in `heap.rs` (`string_length`
and `string_char`) knew the layout, the change was easy to make when the need
was measured in phase 2. A string you can write to is still one character a
word. A constant string, which is every symbol name and literal the reader
makes, is packed: eight characters to a word when all of them are Latin-1, and
two bytes a character, four to a word, when all are below U+10000.
[Eight characters to a word](../part-6-self-hosting/37-eight-characters-to-a-word.md)
tells that story, including why UTF-8 lost.

## A new root, and the test that proves it

The obarray must survive garbage collection, and the collector can only find
what it is told about, so it becomes the system's second root:

```rust
self.storage.root = forward(from, &mut to, self.storage.root);
self.storage.obarray = forward(from, &mut to, self.storage.obarray);
```

One line. Forget it and every symbol in the system is silently reclaimed, the
next read builds fresh ones, `eq` quietly starts failing, and the bug surfaces
somewhere unrecognisable. Chapter 3 warned that adding roots is where this goes
wrong, and this is the first new root since.

The test is worth looking at, because of its second assertion:

```rust
let before = heap.mutate(|mc| mc.intern("PERSISTENT").bits());
heap.collect();
heap.collect();
heap.mutate(|mc| {
    let after = mc.intern("PERSISTENT");
    assert_ne!(after.bits(), before, "nothing moved, so nothing was tested");
    assert_eq!(mc.intern("PERSISTENT"), after, "interning made a second one");
});
```

`assert_ne!` comes first. If the symbol happened to land at the same index it
already had, the test would pass whether or not the obarray was forwarded,
proving nothing while looking green. Checking that it *moved* is what makes
checking that it *survived* mean something. This is the same shape as the
padding trick in chapter 6: when a test could pass by coincidence, assert that
the coincidence did not happen.

## Depth, and a crash that is not an error

The reader is recursive. Reading a list calls itself for each element, which is
the clear way to write it and has one failure mode:

```lisp
((((((((((((((((((((  ... ))))))))))))))))))))
```

One Rust stack frame per level. Enough levels and the stack overflows, which is
not a failed read but a dead process, with no condition to handle and nothing to
report. Three facts make that worse than it sounds. The input is
attacker-controlled the moment a file comes from anywhere but us, and `(` is
cheap to repeat. The wasm32 stack is about a megabyte, fixed at link time,
against eight megabytes for a native thread, so the browser dies first, on input
that was fine on the development machine. And a crash here takes the whole image
with it, and the image is the system.

So depth is counted:

```rust
if depth > MAX_DEPTH {
    return Err(ReadError::TooDeep { at: self.at });
}
```

Two hundred, which is far beyond anything hand-written and far below trouble.

The better answer is an explicit stack, the same move the evaluator is forced
into for different reasons in chapter 2. We did not build it, because we
expected this reader to be temporary: tier 1 of the language would move the
reader into Lisp, and this file would be deleted. Building the careful version
of code with a known deletion date seemed a poor trade, while building the
version that cannot kill the process was not optional.

That prediction missed. Tier 1 did write a reader in Lisp (chapter 38), and
since chapter 40 a built world reads everything with it. But the Rust reader
was never deleted, because something has to read the prelude and the compiler
before any Lisp can run, and the cold build, the build of a world from nothing
(chapters 32 and 41), still reads every system file with it, the library
included. So the reader this chapter built is permanent after all, and it
still counts depth to two hundred where an explicit stack would have no
limit. Nothing has needed
more: what it reads is Quokka's own source, the bootstrap REPL's input and the
interpreted leg of the differential tests.

## Reading allocates, and contains no rooting code

Every list the reader builds is cons cells, and every cons cell is an
allocation. Chapter 3 named the reader as the canonical place where a value held
across an allocation gets reclaimed, the bug that chapter 4 spent itself
preventing.

There is no rooting code in this module, not one line. Everything happens inside
a single `mutate`, so no collection can intervene, so holding a partially built
list across an allocation is simply safe. Chapter 4's cost, that collection
happens only between mutations, and chapter 4's benefit arrive together in the
same file, and the benefit is the absence of code. A shadow-stack design would
have put a `Scope` and a `Root` and a `get` on every line of this chapter's
code, which is as close to a measurement of that decision as we are going to
get.

## The printer, and the P in REPL

A reader with no printer is invisible. You cannot see what was read, the REPL
cannot show its work, and the differential tests of chapter 10 have nothing to
compare. So there is a printer, deliberately minimal, and what it cannot do is
worth naming.

It cannot print cycles. A list whose tail points back at itself prints forever,
and Common Lisp's answer is `*print-circle*`, which detects sharing and prints
`#1=(a . #1#)`. That is deferred, and until then a blunt length limit stops the
printer rather than the process, which is a crude stand-in and the code says so.

It also does not distinguish `princ` from `prin1`. Common Lisp separates
printing *for a program to read back*, with strings quoted and characters as
`#\a`, from printing *for a person*, which shows contents only. Only the first
exists here, because that is what a REPL and a test oracle want.

The round trip is also how the reader gets tested. Read text, print it, compare
to what went in. If the text survives, the structure was almost certainly right,
and one assertion covers the whole path.

## Four bugs

Three were found by tests, which is the system working.

Quote was broken. `'foo` reads as the list `(QUOTE FOO)`, and the reader upcases
every symbol it reads, as Common Lisp does, so `foo` and `FOO` are one symbol.
But the `quote` the reader inserted was interned lowercase, so it was a
different symbol from the `QUOTE` any program would write, and nothing would
ever have matched it. That is invisible without a test that reads `'foo` and
looks at the result.

An unterminated `#|` comment was swallowed. Skipping whitespace hit the end of
input, returned quietly, and left the position at the end, so the reader
reported "nothing to read" rather than an error. The fix is a signature:
skipping whitespace is *fallible*, and saying so in the type makes the caller
handle it. A function that can fail and returns nothing is a trap.

`((()))` is `((NIL))`. The test said `(((NIL)))` and the reader was right. It is
worth including because a test disagreeing with the code is not evidence about
which of them is wrong, and the habit of checking by hand rather than adjusting
whichever is easier to change is what keeps a test suite honest.

### And one the compiler found

Threading the `'h` brand from chapter 4 through every reader signature is
tedious, and the first draft avoided it:

```rust
fn rebrand(v: Value<'_>) -> Value<'static> {
    Value::from_bits(v.bits())
}
```

A `'static` value outlives every mutation, so that function is a door through
the exact wall chapter 4 is about, written by the person who wrote chapter 4,
four chapters later, while thinking about signature noise rather than safety.

The compiler refused it, and the correct version turned out not to be a
workaround at all: making the reader generic over the brand is right, because
doing anything with a form needs the heap anyway, so every caller is already
inside a mutation.

This is the honest argument for compile-time guarantees over careful
conventions, and it is an argument from evidence rather than principle. The rule
was known. The chapter explaining it was written. The shortcut still looked
reasonable in the moment, because at that moment it presented as a *signature*
problem rather than a *safety* problem, and a convention would have let it
through.

## Where this leaves us

```text
quokka> (fact 20)
(FACT 20)
quokka> '(1 "two" #\3)
(QUOTE (1 "two" #\3))
quokka> (1 2
; input ended inside a list
```

Text goes in, structure comes out, and structure comes back as text. The REPL
has its R and its P, and collects between lines when the heap asks, which is the
first use of `wants_collection` from chapter 5 by something that is not a test.

What is missing is the E. `(fact 20)` reads as a list of two things and that is
all that happens to it; nothing yet knows that the first is a function and the
second an argument. That is
[the next chapter](09-what-a-form-means.md), and it is
the one chapter 2 has been waiting for.
