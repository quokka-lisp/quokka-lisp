# Bytes and doubles

> *Where this fits.* Chapter 55 built Common Lisp's arrays: general vectors,
> strings and bit vectors as the simple ones, a header in front of any
> other, and every other element type *upgraded* to `t`, an element a word.
> This chapter adds two kinds that keep their elements packed, as SBCL
> does: vectors of `(unsigned-byte 8)` and of `double-float`. Pictures,
> sounds, file contents and network data are made of the one, and the
> sample buffers of computed sounds of the other.

*Status: done, issue #153, step B of phase 5, with chapters 104 and 105.*

## A picture at a word a byte

Common Lisp lets an implementation decide which element types it keeps
specially; anything else is upgraded to a type it does keep, and `t` holds
everything (CLHS 15.1.2.1). Until now Quokka kept characters, bits and
nothing, so

```lisp
(upgraded-array-element-type '(unsigned-byte 8))
```

answered `T`, and an array of bytes took a word, eight bytes, for each
byte. A picture of 320 by 180 pixels at four bytes a pixel was 1.8 MB of
heap, about as much as a whole world, and the collector, which copies
everything alive at every collection, would copy all of it each time. The
design's images, sounds and files had all been written on the assumption
of arrays that did not exist.

## Two raw objects

Both new kinds are raw objects, which the collector copies without looking
inside, like strings and bit vectors. A `ByteVector` has its count in its
first raw slot and the bytes after it, eight to a word, the same layout as
a packed string's characters (chapter 37). A `DoubleVector` is one double's
64 bits a word with no box, so its length is its number of slots.

Reading a byte is a shift. Reading a double has to make a box, because
every double Lisp sees is a heap object (chapter 48), so `aref` on a vector
of doubles allocates, as it does in SBCL; storing one takes the number out
of its box. Each kind refuses what it cannot hold: 256 or a symbol in a
byte vector, an integer in a vector of doubles, both as `type-error`s,
because SBCL does not convert an integer into a double behind your back.

Everything else is Lisp. `upgraded-array-element-type` asks, in order,
whether a type is a subtype of nil, `bit`, `character`, `(unsigned-byte 8)`
and `double-float`, so `(integer 0 255)` and `(mod 256)` become bytes and,
since Quokka has one float format, every float type becomes doubles. SBCL
has more packed kinds than we do, and keeps `(unsigned-byte 4)` as itself
where we give it bytes; an upgrade only has to be a supertype, so both
answers are correct.

The integer types that `make-array` is given most, `(unsigned-byte N)`,
`(signed-byte N)` and `(mod N)`, are answered at once by looking at N
(`%integer-element-upgrade`): an `(unsigned-byte 1)` holds bits, anything
up to `(unsigned-byte 8)` or `(mod 256)` bytes, and the rest, with every
`signed-byte`, general elements. At first they went through the five
questions like any other type, and each question of `subtypep` asked
afresh costs tens of thousands of steps. Nobody noticed while `subtypep`
kept every answer it had ever worked out, because some earlier test had
always asked the same question. When we bounded that memo (#264, chapter
107), ansi-test's PRINT.VECTOR.2, which makes a vector of each
`(unsigned-byte 2)` to `(unsigned-byte 100)`, found its answers gone and
took fifteen million steps where ten were allowed (#308).

The type algebra learned the two new element types,
and the sequence functions make their results the same kind as their
argument, so `subseq` of a byte vector is a byte vector.

The upgraded type `(unsigned-byte 8)` is a list, and the type algebra
compares element types with `eq`. So it is always the same list, kept in a
variable, `%octet`, and `upgraded-array-element-type` and
`array-element-type` both return that one.

Hashing needed one thought. An `equalp` hash table must find `#(1 2)` when
asked with a byte vector or a vector of doubles holding the same numbers,
so the hash goes element by element, and for doubles it reads them
unboxed, since a hash must not allocate.

## What did it cost?

Two object types, two primitives to make them, and the two kinds in
`array.rs`'s reading and writing; in Lisp, a few lines in each of the
array, type and sequence files. The picture is 230 KB now. A new
differential file, `packed-arrays.lisp`, holds both kinds to SBCL. The two
object types are the last of the three changes of image format that phase
5 makes at once: image format 12, which no older world can be loaded into.
