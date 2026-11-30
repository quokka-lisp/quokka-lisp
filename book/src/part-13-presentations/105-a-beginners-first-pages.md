# A beginner's first pages

> *Where this fits.* Chapter 104 brought in `loop`, the first thing a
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

The time comes from the host (chapter 101), in milliseconds since 1970.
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

## Documentation strings

`(documentation 'name 'function)` needs the string from the `defun`, and
nothing kept it. We did not add a table filled at definition time: the
world already records every definition a program evaluates, with its form
(chapter 84), and the string is in the form. So `documentation` looks in
three places: a string given to `(setf documentation)`, then the recorded
definition, then the slot that a class, a generic function or a method
keeps its string in. The system's own definitions are not recorded, so
`(documentation 'car 'function)` answers nil, which CLHS permits, until the
system keeps its definitions' text (#151).

## Yes or no

`y-or-n-p` and `yes-or-no-p` ask on `*query-io*` and read a line until the
answer is one they know, ignoring case and spaces around it. In the
environment `*query-io*` is the listener, so the question appears there.

## What did it cost?

No Rust. Three new library files, `random.lisp`, `time.lisp` and
`documentation.lisp`, and changes to the printer, `format` and the reader.
The differential files `random-time-documentation.lisp` and `format.lisp`
hold the new functions to SBCL where SBCL's answer is defined, and only to
their properties where it is not.
