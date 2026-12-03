# The names with a percent sign

> *Where this fits.* Reading the prelude, you keep meeting names like
> `%set-aref` and `%macro-function`, and nothing has explained them. This
> chapter is that explanation. By the end you will know what the prefix means,
> what each of the thirty-one names tier 0 had when this chapter was written
> was doing there, and why a back door that size is a sign of something
> missing rather than something clever.
>
> *Status: a census of tier 0, the prelude and the primitives it called,
> taken before the compiler and the library existed. The prefix has spread
> far beyond these names since, chapter 36 put every one of them in a
> package, and some of the entries below have changed; each is told where
> it stands.*

## What the prefix does and does not mean

They are not special forms. That is the natural guess, since they look
reserved and they appear in the prelude and not in anybody's program, so they
must be something the evaluator knows about. Almost none of them is. The
prefix says nothing at all about *what kind of thing* a name is. It says one
thing only, which is that this is Quokka's rather than Common Lisp's, and you
should not write it in a program.

When this chapter was written, tier 0 had thirty-one `%` names, and
underneath that single meaning they were four quite different kinds of
thing.

| Kind | How many |
| --- | --- |
| Primitives, written in Rust | 15 |
| Functions and macros written in Lisp, in the prelude | 15 |
| Special operators | **1** |
| Symbols with names the bootstrap reader cannot type | 3 |

So one of the thirty-one `%` names was a special operator. The rest were
ordinary functions; it is just that half of them happen to be implemented in
Rust and half in Lisp, and from a program's point of view there is no
difference, since `(aref v 0)` and `(elt v 0)` are both just calls and only
one of them is a primitive.

The count is that census and no more. The compiler and the library are
written with the same prefix, and the `%` names now number well over a
thousand: about a hundred primitives, and the helpers of every macro and
function in the prelude, the compiler and the library. `%handler-case` is
still the only one that `special-operator-p` calls a special operator. The
kinds have not changed, and the sections below are still a fair guide to
why a name has a `%` on it.

## Why the convention exists at all

Rule 6 says:

> Quokka-specific extensions go in their own packages, never in
> `COMMON-LISP`.

That is the right rule and Quokka cannot follow it, because it has no
packages. Packages are tier 1, phase 2, and chapter 8's keyword namespace is
deliberately two-sevenths of one (see issue #20 for why that was enough).

In a real Common Lisp, every one of these names would be a package-internal
symbol. SBCL writes `sb-impl::%make-array`, and the double colon is the
language itself saying *you are reaching inside*. Quokka has one namespace for
everything, so the warning has to live in the name. `%` is a convention where
there should be a mechanism, and it is enforced by nothing: a program that
calls `%set-aref` works, it will break when packages arrive, and nothing will
have warned it.

## The fifteen primitives

Grouped by *why* they exist, which is more useful than listing them
alphabetically. None of them is here because somebody preferred Rust.

### Writers that `setf` expands into

| | |
| --- | --- |
| `%set-symbol-function` | puts a function in a symbol's function cell |
| `%set-aref` | writes a vector or string element |
| `%set-gethash` | writes a hash table entry |

Common Lisp has no name for any of these. Writing a vector element is
`(setf (aref v i) x)`, and `(setf aref)` is not a symbol you can define a
function on. It is a *place*, and `setf` is a macro that has to expand into
something. These are the something.

Chapter 19 tells the story of what that cost: until `setf` existed, these were
the only way to write anything, and they are invisible to SBCL, so two whole
features were untestable against the standard. That is the single strongest
reason this list should be short.

### Things Common Lisp spells with arguments Quokka cannot express

| | Common Lisp | What is missing |
| --- | --- | --- |
| `%make-vector` | `make-array` | dimension lists, `:element-type`, fill pointers |
| `%make-hash-table` | `make-hash-table` | a primitive cannot take `&key` |
| `%intern` | `intern` | takes a **package** |
| `%string-append` | `concatenate` | takes a **sequence type** |
| `%vector-to-list` | `coerce` | takes a **type** |

Three of those are waiting on the same thing: Common Lisp's name takes a
*type* or a *package* as an argument, and Quokka has neither a type system nor
packages. `(concatenate 'string a b)` cannot be written when `'string` means
nothing. So the narrow version gets a `%` and the general one waits.

The first two are a different problem. A primitive's arguments are positional,
and `make-array` and `make-hash-table` are defined in terms of keywords, so
the prelude wraps each in a real function with a real `&key` lambda list,
which is how `(make-array 3 :initial-element 'x)` works.

### Things whose Common Lisp counterpart has a *different contract*

| | Why not the standard name |
| --- | --- |
| `%macro-function` | CL's returns a function, and looks in an environment for local macros first. This returns the macro object itself, from the symbol alone. |
| `%gethash` | CL's returns **two values**: the value, and whether the key was present. This takes the value to give back for a missing key, and returns one. |
| `%sequence-length` | Only handles vectors and strings; the list case is in Lisp, and `length` dispatches. |

This is the group where taking the standard name would have been worse than
not having it. A `macro-function` that returns the wrong shape of thing is a
trap, because code written against Common Lisp would compile, run, and do
something subtly wrong. A name with a `%` on it cannot be mistaken for the
standard's.

Two of the three rows said something else when this chapter was written.
Then a macro's expander was a closure that took the argument forms, where
CL's takes the whole form and an environment; chapter 64 gave Quokka's
expanders CL's two arguments. The difference left is smaller and still
real: the macro object is not a function, `functionp` says no, so the
library's `macro-function` hands back a function that calls it, and looks
for a `macrolet` macro in the environment it is given before it asks
`%macro-function` for the global one. And when this chapter was written
Quokka had no multiple values, so `gethash` could not be CL's; chapter 23
built them, and the prelude's `gethash` is now CL's, over the primitive:

```lisp
(defun gethash (key table &optional default)
  (let ((found (%gethash key table %hash-missing)))
    (if (eq found %hash-missing)
        (values default nil)
        (values found t))))
```

`%hash-missing` is a gensym made when the prelude loads, so no program can
have stored it as a value, and finding it means the key was not there.

### Things that need the class system

| | |
| --- | --- |
| `%condition-type` | CL uses `type-of` and the class hierarchy |
| `%condition-message` | CL uses readers like `simple-condition-format-control` |
| `%conditionp` | CL uses `typep` against the `condition` class |

All three were written as placeholders for phase 3. And one of them had no
caller at all, which writing this chapter is what found out, and which is a
decent argument for writing it. They stayed when phase 3 built the class
system. The cold build's conditions are still the machine's own objects,
and the compiler reads any condition through the prelude's
`%condition-type-of` and `%condition-message-of`, which call the first two,
so that the library can define everything above them without the compiler
changing (chapter 80).

### One that exists because calling is the machine's job

`%hash-table-entries` hands back a list of `(key . value)` cells, and the
prelude's `maphash` does the calling. A primitive cannot call a function
(chapter 15), so the primitive returns data and Lisp iterates over it. The
same division as `macroexpand`.

## The one special operator

`%handler-case` (chapter 20).

`handler-case` **is a macro** in Common Lisp, over `handler-bind` and `block`.
The prelude has no `handler-bind` (the library defines one, in chapter
80), so the machinery of pushing a frame that a signal can unwind to has to
be an operator. But calling that operator
`handler-case` would have made chapter 13's "twenty-five special operators" a
lie, so the operator is `%handler-case` and the name people write is a
one-line prelude macro over it. The count of special operators is a claim
about the language, and a language that claims twenty-five and has
twenty-six is describing itself wrongly.

## The fifteen in the prelude

These are not Rust at all. They are ordinary Lisp functions that happen to be
the insides of something:

- `setf`'s expander: `%setf-place`, `%setf-through`, `%setf-unknown-place`,
  `%define-setf-writer`, and the table `%setf-setters`.
- `defstruct`'s code generator: `%slot-name`, `%slot-default`,
  `%map-slot-names`, `%symbol-concat`, `%defstruct-constructor`,
  `%defstruct-predicate`, `%defstruct-copier`, `%defstruct-accessors`.
- Two error reporters, `%destructuring-too-short` and
  `%destructuring-too-long`, called from code the lambda-list rewriter
  generates (chapter 18).
- One tree walk, `%mentions-return-from`, which decides whether `defun` needs
  an implicit block (chapter 16).

Every one is a helper for a macro. In a real Common Lisp they would be
internal symbols in the implementation's package and a program would never see
them; here they sit in the same namespace as `car`, distinguished only by
spelling.

## The ones you cannot type

A fourth category, and the most interesting one, because these are hidden by a
mechanism rather than a convention:

| | Where | Chapter |
| --- | --- | --- |
| `UNQUOTE MARKER` | the bootstrap reader, between reading `,` and handling the list | 15 |
| `SPLICE MARKER` | the same, for `,@` | 15 |

Each name **contains a space**. The bootstrap reader has no `|bar quoting|`,
so a space ends a token, and *no input it reads can produce these symbols*.
They are not hidden by a naming convention anybody could ignore. They cannot
be written.

That difference matters. `%set-aref` is a request; a marker is a guarantee.
The first relies on a programmer reading a prefix and deciding to behave; the
second relies on there being no way to make the symbol at all. Where
correctness depends on the distinction, as it does when a comma marker must
not be forgeable, the convention was not good enough and the guarantee was
used instead. A rule that can be followed needs discipline, and a rule that
cannot be broken needs none.

A built world reads with its own reader, written in Lisp, which has `|...|`
because Common Lisp requires it, so there the space no longer stops anyone:
`quokka::|UNQUOTE MARKER|` reads as the symbol of that name. The backquote
markers do not mind: only the bootstrap reader makes them, and nothing in a
built world gives a symbol of that name any meaning. The Lisp reader's
backquote has markers of its own, and they are kept safe another way: they
are made with `make-symbol` (`lisp/library/reader.lisp`), so they are in no
package, and no name a program can type finds them.

The table had a third row until the review after phase 5. The unsupplied
marker, the value a lambda list gives a parameter that got no argument
(chapter 18), was an interned symbol named `UNSUPPLIED MARKER`, kept safe the
same way. In a built world `quokka::|UNSUPPLIED MARKER|` named it, and
passing it as an argument made a supplied argument look unsupplied (#248).
It is now a symbol in the heap's static area that no package holds and no
name finds, so its guarantee is kept by where it lives instead of by what it
is called.

## What the convention costs, and when it goes

When this chapter was written, before there were packages, the convention had
three costs, in order of how much they mattered.

1. Each one is a hole in the differential tests. SBCL has no `%set-aref`, so a
   behaviour reachable only through one is not *different* from the oracle's,
   it is inexpressible to it, and has to fall back on Rust tests that check
   Quokka against its author's expectations. Chapter 19 describes pulling
   `setf` forward from tier 1 for exactly this reason.
2. It was enforced by nothing. A program that called these worked then and
   would break later.
3. It was a flat namespace pretending to be a structured one. Three genuinely
   different kinds of thing wore the same prefix, and the prefix could not
   tell you which.

We expected all three to go away at the same moment, in phase 2, when packages
arrived (#20). `%set-aref` would become `quokka-internal::set-aref`, the double
colon would be the language saying what the percent sign was only hinting, and
the list in this chapter would become a package export list, which is a thing a
machine can check. Until then, we wrote, a name in Quokka that starts with `%`
was scaffolding, and none of it was meant to survive contact with a package
system.

Packages arrived and the prefix stayed.
[Whose symbol is it?](../part-6-self-hosting/36-whose-symbol-is-it.md) is that
work. The symbols moved, as predicted: every `%` name is an internal symbol of
the package `QUOKKA`, so `(find-symbol "%SET-AREF" "QUOKKA")` answers
`:INTERNAL`, and a program in `COMMON-LISP-USER` that types `%set-aref` gets a
new symbol of its own, with no function. The names the standard does not have
and a program may use are exported from Quokka's other packages, such as
`QUOKKA-MOP` and `QUOKKA-THREAD`. So the second and third costs are gone.

But `%set-aref` is still called `%set-aref`, rather than becoming `set-aref`
inside its package, because the prefix turned out to be doing a second job this
chapter did not notice: inside a package it still says *implementation, not
API* at a glance, which is exactly why SBCL writes `sb-impl::%make-array` with
both the package and the percent sign. The third cost was real, and the
package answered it, but the prefix was not only a stand-in for a package. The
first cost has not gone
and will not: a name SBCL does not have stays inexpressible to the oracle
whatever package it lives in.

---

**References.** CLHS 11 for packages, and 11.1.2.1.2 for why binding
`COMMON-LISP` symbols is undefined behaviour, which is the rule `%` exists to
keep. The SBCL source, for how a real implementation does this with
`sb-impl::` and `sb-int::`; the convention there is exactly the same, with a
mechanism behind it.
