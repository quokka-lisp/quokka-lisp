# Saving a world

> *Where this fits.* The last chapter of the substrate, and the one where the
> earlier decisions are collected. A whole running system, mid-computation if
> that is where it was, can be written to a file in one `write` and resumed
> from it in one `read`, with no pointer patching and no second representation
> of anything, and the same file loads in a browser and on a laptop. Two
> decisions made chapters ago are what make that possible at all.

*Status: designed in phase 0, built in phase 1. The one root the design
drew became twenty-two scalars in the image's header, and the question of
versions was decided in #145; chapter 30 tells the format as built, and
this chapter tells both.*

A Lisp machine did not start by running a build. It started by loading an image,
the entire contents of memory, written to a file and read back, with every
object exactly where it had been. You did not launch the system; you resumed it.

Quokka works the same way, and two decisions already made are what allow it.

## What is in an image

An image file is a short header and the heap's words:

```text
image file
┌───────────────────────────────────────────┐
│ magic "QUOKKA\0\0"  ·  format version     │
│ heap size in words  ·  checksum           │
│ 22 scalars: the obarray, the registers,   │ ← everything that persists
│   the program counter, ...                │   is reached from these
│ how many primitives and opcodes           │
├───────────────────────────────────────────┤
│ heap words 0 .. n                         │
│   every reference inside is an            │
│   offset into this same array             │
└───────────────────────────────────────────┘
```

The *scalars* are everything about the heap that is not one of its words.
Two of them carry most of the world. The obarray is the list of every
interned symbol, and through the symbols every global value, every function
and every package is reached. The register that names the running process
reaches the ring of processes, each holding its saved registers and its own
stack. The rest are the running process's registers, its program counter and
stack pointers, and a few counters.
[Saving the world](../part-5-the-image/30-saving-the-world.md) lists all
twenty-two and tells how each arrived.

Loading is: read the words into a fresh array, read the scalars, carry on.

That is not what this chapter first drew. The design of phase 0 had one
reference in the header, a root at index 1024, and a root object in the heap
with everything meant to survive hanging off it: the obarray, the packages,
the processes. Phase 1 built a header of scalars instead. The machine's
registers live beside the heap's words rather than in an object among them,
and the image writes them out as they stand, with the obarray beside them,
so no root object is needed to gather them. A `root` scalar is still among
them, but no world puts anything there; only the tests use it, to keep a
value alive across a collection.

## Two root sets that turned out to be one

The roots of chapter 3, what the collector starts from, and the root in the
design's diagram looked like different things when this chapter was written:

| | GC roots | The image root |
| --- | --- | --- |
| Purpose | what is live *right now* | what persists |
| Lifetime | transient; meaningless after a restart | permanent |
| How many | about a dozen slots (fifteen now, chapter 3) | **one** |
| Saved? | no | yes — it *is* the save |

As built they are nearly the same set. The collector starts from the
scalars that hold references, the obarray, the registers and the root, and
from two caches that help find symbols quickly. The image saves the same
scalars, and empties the two caches before it saves, since they are not part
of the world and are made again as they are needed. So what is live right now
and what persists are found from the same words.

Saving happens between slices, when no Rust code is mid-way through anything.
By the brand of chapter 4 no Rust variable can hold a heap value then, so
everything the computation is using is in the registers or reachable from
them, and what remains is the scalars and a block of words.

## Why the same file loads in a browser

This is the decision from chapter 1 collecting its dividend.

References in Quokka are offsets, not addresses. `→4` means "index 4 of the heap
array", and that statement is true whether the array sits at `0x7fff8a2c0000`
in a macOS process or at offset `0x10000` in a WebAssembly linear memory.
Nothing in the image refers to a machine address, so nothing needs relocating:
load the bytes, and every reference is already correct.

Storing real pointers instead would mean either walking the entire heap on load
to rewrite every reference, which is slow and error-prone, or demanding that the
operating system map the file at exactly the address it was saved from, which is
impossible across native and WebAssembly.

A few other things have to hold, and do:

- Words stay 64 bits even on wasm32. The host's pointers are 32 bits there,
  but our values are offsets into our own array, so the format does not change.
- Everything is little-endian. WebAssembly is defined that way, and so are
  x86-64 and ARM in practice, so there is no byte swapping. The magic number
  catches it if that ever stops being true.
- No host state goes into an image, ever: no file handles, no callbacks, no
  addresses, no credentials. An image contains Lisp objects and nothing else.
- The browser's limit is a size ceiling rather than a difference in format.
  WebAssembly linear memory tops out at 4 GiB and browsers cap it lower, so an
  image saved from a large native session may not load in a browser. The loader
  should say so clearly rather than truncating, which is why
  `Value::word_index` documents that case rather than silently narrowing.

## Why a few words are enough

The phase 1 gate is that an image "saves, reloads and resumes where it left
off", not that it resumes at a fresh prompt but that it continues the
computation that was in progress. For a handful of words in the header to be
enough, that computation has to be reachable from them.

It is, because of chapter 2. The evaluator's state is not on the Rust call
stack. The running computation's frames are on its operand stack, a vector in
the heap that a register names, and every other process keeps its registers
and its stack in its process object, on the ring the running process's
register reaches. What the VM was doing is just more heap data, and gets saved
like anything else. The design said the same with one root in place of the
scalars, and the argument did not change when the root did.

In a recursive-evaluator design this would be impossible. The live computation
would be spread across the Rust call stack, which cannot be serialised. You
could save a heap, but never a running system: you would have to quiesce to a
fresh REPL prompt first, and "resume where it left off" would be a sentence you
could not write.

That is the yielding decision paying for itself a third time. It bought
resumable execution, it bought a tiny GC root set, and now it buys saveable
images. Three chapters, one constraint.

## The idea underneath

"Offsets, not addresses" and "everything reached from a few words in the
header" are the same idea applied at two scales: make the heap
self-contained, so that its meaning does not depend on anything outside
itself. Once that is true, saving is `write(bytes)`, loading is
`read(bytes)`, and portability is free rather than earned.

Most language runtimes cannot do this. CPython, V8 and the JVM are not missing
the idea; their heaps are full of raw pointers and references to host resources,
so "the heap" is not a closed world. Lisp machines and Smalltalk could do it
because they were closed worlds from the start, which is exactly what Quokka's
"one world" principle is buying, and why the discipline about what may not enter
the image is worth keeping from the first commit.

## How it turned out

This chapter was written in phase 0 as a design, because the decisions that make
images possible were made then and the reasoning belonged next to them. Phase 1
implemented it and the prediction held: saving is `to_le_bytes` over the heap's
words and loading is the inverse, with no pointer patching and no second
representation. [Saving the world](../part-5-the-image/30-saving-the-world.md)
is the working version. Its header holds scalars where this chapter drew one
root, as told above, and it found one more thing this chapter did not
foresee, that the collector's torture padding has to be switched off before a
heap is written.

## What was undecided, and what still is

This chapter ended with three open questions. Two have been answered since.

Versioning was the first: what happens when a newer VM meets an older image,
refuse or migrate? Both, in a sense. The loader refuses any format but its
own, and says to rebuild the image from source. And a world is to move to a
new format through its source (#145, decided 28 Nov 2026): it writes out
its definitions, whose text it keeps, and its data, and a fresh world of the
new format reads them in. We chose that over a reader in Rust for each old
format, because those readers would grow with every layout the heap has had,
and the format is at version 14. The path is decided and not yet built, so a
change of format still loses a stored world, and the browser's start page
says so (chapter 117).

Growing and shrinking was the second. Phase 1 answered it as this chapter
guessed: saving collects first, so the image is exactly the live data,
compacted, and the loader takes its heap limits from the host that loads it
rather than from the image (chapter 30).

Sharing is still open. `docs/design.md` notes that opening someone else's
image means running their code. Part of that has been settled since: loading
checks every object, every register and every compiled function, so no image
can break the machine (chapter 30), and the design keeps credentials out of
images altogether. What
a world you did not write may do once it runs is a security model rather than
a detail, and it has not been worked out.
