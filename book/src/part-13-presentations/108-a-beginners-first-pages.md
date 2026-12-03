# A beginner's first pages

> *Where this fits.* Chapter 107 brought in `loop`, the first thing a
> newcomer following a book would miss. This chapter adds the next few:
> tabulation in `format`, random numbers, the clock, documentation strings
> and asking yes or no. None is hard, and each was missing for a reason
> worth a paragraph. With them, the first chapters of *Practical Common
> Lisp* and our three tutorials run as written, as far as the library is
> concerned.

*Status: done, issue #146, step C of phase 5.*

## Tabulation needs a column

The third chapter of *Practical Common Lisp* prints a table of CDs with

```lisp
(format t "~{~a:~10t~a~%~}~%" cd)
```

and `~10t` means "move to column 10". To do that, `format` has to know
which column the stream is at, and our streams did not: a stream remembered
only whether the last thing written ended a line, which is all
`fresh-line` needs. The obvious repair was to count columns on every write,
and we did that first. The step benchmark, a standing test that fails
when a common form costs more steps than it did (#169), caught it at
once: `(format nil "~D" i)` cost 5% more, and printing a symbol 3%,
because every write into a string now scanned its characters for a
newline.

So the two kinds of stream do it differently. A string stream keeps its
old flag, and works out its column only when `~T` asks, by counting back
through the characters it holds to the last newline. The console cannot
look back at what it has sent to the host, so it counts as it writes; but
every console write is a host request already, and the counting is lost
in its cost. A stream a program defines answers `stream-line-column`, as
the listener's does. The rules for where `~T` goes are SBCL's, down to its
habit of writing two spaces to a stream that cannot say its column, which
CLHS names as the last resort.

One more thing fell out. When the person types a line at the console, the
terminal shows their Enter and the cursor is at the start of a new line,
but the world never wrote that newline and its count was still at the end
of the question. A `~&` after an answer then left a blank line. Reading a
line now sets the console's column to 0.

## Random numbers without chance

`random` needs a generator, and CLHS does not say which. SBCL uses the
Mersenne Twister. We chose xoshiro128**, published by Blackman and Vigna in
2018: its state is four 32-bit words, and one step is a few shifts,
rotations, exclusive ors and two multiplications by small numbers, so every
value stays inside a fixnum. A program cannot depend on SBCL's sequence in
any case, since the standard leaves it open.

The first version took more than a thousand steps for each number, and a
loop of four thousand calls ran out of its budget. The generator's step had
been written with `logand`, `logxor` and `ash`, which take any number of
integers of any size, and each call went through the general path for
bignums. Written over the fixnum primitives, with shifts as products and
quotients by powers of two, the same function gives the same numbers in a
small fraction of the steps.

A world starts with the same `*random-state*` every time, as SBCL's does,
so a program that does not ask for a fresh one runs the same way twice.
`(make-random-state t)` seeds one from the host's clock, since the machine
has no source of chance of its own, any more than a clock. A random state
is a structure, so it prints as `#S(RANDOM-STATE ...)` and reads back as
the same state, which CLHS asks for.

## The clock

The time comes from the host (chapter 104), in milliseconds since 1970.
Common Lisp counts *universal time* in seconds since 1900, so
`get-universal-time` adds the seventy years between, and
`decode-universal-time` turns a count of days into a date with Howard
Hinnant's `civil_from_days`, which works in cycles of 400 years so that no
leap year is a special case. The host does not say which time zone it is
in, and a browser tab has no operating system to ask, so a decoded time is
in Greenwich time unless the caller names a zone. `time` reports the real
time a form took; the machine cannot tell time spent computing from time
spent waiting, so `get-internal-run-time` is the real time too, which CLHS
allows.

`encode-universal-time` checks each field as SBCL declares it: a second
from 0 to 59, a month from 1 to 12, a zone that is a rational from -24 to
24, and an answer that is a universal time, so nothing before 1900. Month
13, hour 24 and a float second are `type-error`s. Thirty-first February is
taken, since SBCL takes it, and comes out as 2 March. A year below 100 is
the year with those last two digits within fifty years of now, and one
exactly fifty years ahead counts as fifty years back, so in 2026 a year of
76 is 1976. The first version checked nothing and counted that year as
2076; the review after phase 5 measured both against SBCL (#260).

Writing the checks found a trap in `check-type` itself. Its expansion
wrote the message's "of type (MOD 60)" when the form was expanded, and
`time.lisp` is compiled while the library is still loading, before the
printer can print a list. The message is now written when the error
happens, as SBCL writes it.

## Documentation strings

`(documentation 'name 'function)` needs the string from the `defun`. We did
not add a table filled at definition time: the world already records every
definition a program evaluates, with its form (chapter 84), and the string
is in the form.

Where a string lives decides what happens to it when the definition is
made again, and SBCL answers that differently for two kinds of definition.
A function, a macro, a compiler macro or a setf expander keeps its string
with the object the definition made, so a new `defun` has its own string,
or none, whatever was said of the old one. A variable, a class, a type, a
structure or a generic function keeps its string with the name, so a
`defvar` or a `defclass` without one leaves the string it had. Quokka keeps
each where SBCL does:

1. A string given to `(setf documentation)` for a function or a macro is
   kept in a table under the function or the macro object, so `(setf
   (documentation 'f 'function) ...)` and `(setf (documentation #'f t)
   ...)` set one string. Without one, the string is the recorded defining
   form's, if that form made the object the name has now. A string given to
   a name before it names a function is asked for last, so a `defun`
   without one leaves it, as SBCL does.
2. A variable's, a type's and a structure's string is on the name's
   property list, set by a definition that has one and by `(setf
   documentation)`. A setf expander's is there too, since `defsetf`'s short
   form makes no object to keep it with, but every definition of one sets
   it, to its string or nil.
3. A class, a generic function, a method and a slot definition each keep
   theirs in a slot, which a redefinition without a string leaves alone.
   A condition is the exception: SBCL's `define-condition` without a
   string leaves its condition none, and so does ours.

We first built it differently. Every string given to `(setf documentation)`
went in one table under the name and the documentation type, and the table
was asked first, so it hid the string of every later definition: after
`(setf (documentation 'f1 'function) "new f1")`, a `defun` of `f1` with a
string of its own still answered "new f1", and one without a string did
too, where SBCL answers nil. A string set through `'f1` was not seen
through `#'f1`. The review after phase 5 found it (#259), measured against
SBCL for each kind of definition, and that measurement is now the
differential file `documentation-redefined.lisp`.

A macro's string asked for through its function, `(documentation
(macro-function 'm) t)`, needed one more change. A macro object is not a
function in Quokka (chapter 51), so `macro-function` hands back a function
that calls it, and it made a new one every time it was asked, which nothing
could recognise afterwards. It now makes one for each definition and keeps
it on the symbol, so asking twice gives the same function, as in SBCL, and
`documentation` can tell which macro a function stands for.

That cache cost us a lesson about closures. The first version made the
function inside the frame that also held the cache's previous entry. Our
closures keep the whole scope they were made in, a link to the
environment rather than copies of the variables they use (the linked chain
chapter 24 chose), so each new function kept the one before it alive, and
through it the macro of every earlier generation. The fixpoint, our check
that a world rebuilt from a rebuilt world is the same world (chapter 42),
found it: the third generation was 257 words larger than the second. A
closure that keeps more than it uses is called not **safe for space**.
The function is now made by a small function of its own, whose frame
holds only the macro.

The system's own definitions are recorded, with their text, since chapter
118 (#151), but the library writes its documentation in comments, not in
strings, so `(documentation 'mapcar 'function)` finds a definition with no
string in it and answers nil. `(documentation 'car 'function)` answers nil
too, for another reason: `car` is a primitive of the machine, which no
defining form made, so there is no definition to look in. CLHS permits nil
for any documentation string. When this chapter was first written the
system's definitions were not recorded at all, and that was the reason it
gave.

## Yes or no

`y-or-n-p` and `yes-or-no-p` ask on `*query-io*` and read a line until the
answer is one they know, ignoring case and spaces around it. In the
environment `*query-io*` is the listener, so the question appears there.

## What did it cost?

No Rust. Three new library files, `random.lisp`, `time.lisp` and
`documentation.lisp`, and changes to the printer, `format` and the reader.
The differential files `random-time-documentation.lisp`,
`documentation-redefined.lisp` and `format.lisp` hold the new functions to
SBCL where SBCL's answer is defined, and only to
their properties where it is not.
