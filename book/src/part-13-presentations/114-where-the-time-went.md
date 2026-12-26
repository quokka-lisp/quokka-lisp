# Where the time went

> *Where this fits.* Chapter 112 got the Tower of Hanoi on the screen, and
> its last section measured it: a key at the puzzle took about 290 ms in the
> browser, against a target of 4 ms that the speed work of phase 5 (#169)
> had set. This chapter is that speed work's first round: how we found
> where the time went, and what we changed in Lisp and in the machine.

*Status: done, issue #169. The figures in this chapter are of its two
rounds, which left a form at the listener at about 14 ms of the world's
time in the browser, inside its target of 30, and a key at the puzzle at
about 17 ms, against a target of 4. Chapter 120 made a third round, and
chapter 121 ends with today's figures.*

## Two ways to measure

We had two measures, and needed both. The step benchmark (#169's standing
test) counts steps of the machine for forms such as a generic call or
`make-instance`. A step count is exact and needs no quiet computer, so it
is the right measure for a change to Lisp code: if a form takes fewer
steps, the change helped, wherever it runs. But a count cannot say how long
a step takes, and that turned out to matter as much.

For the machine itself we used a sampling profiler, macOS's `sample`,
which stops a running program a thousand times a second and records which
function it was in. Run on `quokka` while it redrew the picture in a loop,
it showed half of all the time in two small functions that check a slot
access. Neither measure would have found what the other found.

To keep the picture in view, the benchmark gained four forms: a record
accessor, one `draw-rectangle*`, a frame's redraw, and a redraw of a
picture like the puzzle's, which cost 389,711 steps.

## What the steps were spent on

Timing the pieces of a redraw one at a time gave a list in which nothing
was large and everything was slow. A few were plain mistakes:

1. `vector-push-extend` took 63 µs a push into a vector with room to
   spare, because it asked `array-dimension`, which copied the list of
   dimensions, and `fill-pointer`, which compared array kinds with `eql`.
   `eql` is a function of the library, a call, where `eq` is one
   instruction, and on small integers the two agree. Every `add-record`
   paid this. It is now 14 µs.
2. `%coordinate` of a ratio took 0.55 ms. Turning the ratio 3/4 into a
   double went through the exact algorithm with a sticky bit that chapter
   70 describes, built for numbers of any size. When numerator and
   denominator are both below 2^53 each is exactly a double, and one IEEE
   division of the two is correctly rounded, so that is now the first case.
   Ratio arithmetic itself went through `gcd` and `truncate`, general
   functions with `&rest` arguments, and now uses Euclid's algorithm on
   fixnums directly.
3. `types.lisp` had redefined the primitive `%bignump` as a Lisp function
   built on a three-argument `<=`, so that every test of whether a number
   was a bignum, all through the numeric code, was a library call.
4. Finding the function that drew a record (chapter 96) walked the stack
   with `member` once per frame, and `member` parses its keyword arguments
   on every call.

Others were the cost of CLOS, which chapter 101 had already started to cut.
An accessor that is the only applicable method now gets an effective
method that reads the slot by its place, checking only that the instance's
wrapper is the class's current one; this is the optimised accessor of PCL.
A setf accessor dispatches on its object alone, so the inline cache serves
it, and went from 630 steps to 169. `make-instance` of a class whose
initialization is all standard now runs a *constructor*: a function made
once per class that fills the slot vector from a plan, which is PCL's
"ctor"; a text record went from 4,894 steps to 1,738.

And some were our own protocol. Each event was read by the full Lisp
reader, under `with-standard-io-syntax`, and each batch of messages written
by the full printer, though both carry only numbers, strings, keywords and
lists. The printer took three milliseconds to write three small
messages, as much as everything else a key at the Hanoi viewer did but
the redrawing, and the reader took 3.3 of a key's 28 milliseconds
natively. Each now has a small reader or writer of its own,
`%read-event-text` and `%wire-text`, which handle just those kinds; the
reader evaluates nothing and makes no symbol but a keyword. A frame worked
out its commands on every event; the list is now kept per class until a
command is defined.

## Typing in a long text

When we wrote this chapter the page sent an editor's whole text with every
key pressed, in an `:edit` event (it sends less now, as the next section
tells), and the small event reader read a string in it a character at a
time. `%position-of-char` looked for the closing quote with one call
of a Lisp function a character, the copy wrote one character a call, and a
string with a backslash in it, which every documentation string has, went
to a slower loop that wrote each character to a string stream. The review
after phase 5 measured it (#236): a thousand characters cost 118,835
steps, and 260,744 with a documentation string in each definition, about 11
and 24 milliseconds in the browser for every key. The Hanoi tutorial's
longest form is 600 characters, and a field of phase 6 or a definition in
the editor of phase 7 can be far longer.

Looking for a character and copying characters is what a loop of machine
instructions does well, so the fix is a primitive, and rule 9 is in the
way: nothing interrupts a primitive, so one that copies a string of any
length is a step of any length. `%string-mismatch` lives with that and
says so. The two new primitives answer it another way. Each looks at or
copies at most 4,096 characters and answers where it stopped, and Lisp
calls it again from there:

```lisp
(defun %position-of-char (char text at end)
  (let ((stop (%string-find-chars char text at end)))
    (cond ((null stop) (%position-of-char-walk char text at end))
          ((eq stop end) nil)
          ((eq (aref text stop) char) stop)
          (t (%position-of-char char text stop end)))))
```

The answer is a hit when it is below the end and the character there is
the one asked for; otherwise it is where the chunk ended, and the search
goes on from it. A call takes a few microseconds, a slice can end between
two calls, and the Lisp pays one call for 4,096 characters where it paid
one for each. The walk in Lisp stays for a string the primitive does not
take, such as one with a fill pointer. `%string-copy-chars` is the same for
copying. The event reader now finds the next quote and the next backslash
with them and copies the runs between the escapes, so a documentation
string costs a few calls more than plain text. A thousand plain characters
are 14,908 steps, eight times fewer, and with documentation strings 39,228.

Tab and Alt-. look for the name at the caret (chapter 119), and the walk
that finds it asked the readtable about every character, two lookups in
its hash tables each, at 230 steps a character. Now it stops at the caret,
since nothing after the caret changes where the name under it begins. It
jumps through the inside of a name or a string to the next character that
could end it, with the same primitive. And it learns what each of the 128
ASCII characters is from a table indexed by the character's code, made
from the readtable and kept until the readtable changes, which is how most
lexers classify characters. Tab at the end of a thousand characters went
from 230,726 steps to 65,916. The profiler (below) found the last third of
that: `>=`, `<=`, `svref` and `not` are functions of the library, each a
call, where `<`, `>` and `aref` are instructions of the machine.

The issue proposed reading only from the start of the top-level form the
caret is in. Finding that start is the difficulty: whether a parenthesis
opens a form depends on everything before it, since a string or a block
comment can begin anywhere, so a start that is always right costs the same
walk from the beginning. Emacs settles for a convention, that an opening
parenthesis in the first column starts a definition, which is wrong inside
a documentation string that has one. We kept the walk and made it cheap.

## Sending only what changed

After that an `:edit` still carried the whole text, and a key still cost
about fifteen steps for each character of it. For a form at the listener
that is nothing. By the end of phase 7 an editor could hold a whole package
(chapter 133), and in a text of a hundred thousand characters a key took
81 ms in the browser, so we came back to it (#309).

The page now sends the whole text once, in its first report of an editor,
and after that what changed: `(:edit :target 17 :change (2 3 6 6 ")")
:start 7 :end 7)` turns the text of the editor's second report into that of
its third: the characters from 6 to 6, none, are now a closing parenthesis. Editors that talk to a language
server do the same (the Language Server Protocol calls it incremental
synchronisation). The page finds the change by comparing the text with the
one it reported last, from both ends.

A change means nothing without the text it is a change to, and the obvious
choice, the text the world holds, is wrong. When you press Enter in an
unfinished form the world puts a new line into its copy and tells the page,
and you may have typed two more letters before the page hears of it. Those
letters are a change to a text without the new line. What both sides do
agree on is the last report, since reports arrive in the order they were
sent. So the world keeps the text of the page's last report beside the
editor's own, and applies the change to that.

They can only disagree if a report is lost, and a Stop does lose them: it
throws away whatever was typed before it and not yet read. The page sends
the whole text again after a Stop, and the numbers at the front of a change
are there for the case we did not think of. If the world does not have the
report a change starts from, or the range is not in the text, it changes
nothing and answers
`(:report 17)`, and the page sends the whole text. Our first run of the
Rolodex tutorial found such a case. A field is drawn again as you type in it
(chapter 124), the new record took over the old one's identity but not its
last report, and Return saved the card with the old telephone number. The
report is now handed on with the identity, and the test that follows the
tutorials fails if the world ever asks.

Whole texts had one advantage we nearly lost. A text that still waited for
the world when the next arrived was simply replaced by it (#194), so a world
slower than the typing had one edit to catch up with, however much was typed.
Changes cannot replace each other, but two that touch can be made one, and
the letters of a word all touch. The host does that in `post_event`, and the
two numbers are what makes it safe: the change from report 2 to 3 and the
one from 3 to 4 become one from 2 to 4.

Measuring first also saved us from a mistake. The issue counted what it cost
to read the event, 49 ms natively for a hundred thousand characters. Putting
one letter into a text of that length with `concatenate` and `subseq`, as
`replace-editor-text` did, took 575 ms, because `concatenate` is written for
any kind of sequence and goes element by element. Had we sent ranges and
applied them that way, a key would have become twelve times slower. The
copying primitive from the last section does it in about 1 ms:

```lisp
(defun %spliced-text (text start end string)
  (let* ((count (length text))
         (after (+ start (length string)))
         (new (%make-string (+ after (- count end)) #\Space)))
    (%copy-chars text 0 start new 0)
    (%copy-chars string 0 (length string) new start)
    (%copy-chars text end count new after)))
```

A key in the listener's editor, there and back in the browser's wasm (run in
Node, the median of thirty):

| Characters in the text | Whole text | What changed |
| --- | --- | --- |
| 100 | 2.5 ms | 2.5 ms |
| 1,000 | 3.2 ms | 2.6 ms |
| 10,000 | 10.3 ms | 2.8 ms |
| 100,000 | 81.3 ms | 4.7 ms |

What is left in the last row is copying, in the world and in the page. Enter
in an unfinished form still reads all of the text, to see whether the form is
complete.

A world saved before this holds Lisp that does not know the new report. Each
world says which version of the protocol it speaks when it shows its screen,
2 until now and 3 from here on, and the page sends whole texts to a world
that says less than 3.

## A step that cost too much

The profiler's answer was about the machine. Three things stood out.

The release build was optimised for size, `opt-level = "s"`, with a
comment that the machine was "meant to be comprehensible, not fast yet".
Optimising for speed instead made everything 15 to 20% faster and the
browser's payload 19% larger, 354 KB beside what was then a world of 3 MB.
We chose speed. Today the wasm is 384 KB and the world about 6 MB, most of
the growth being the system's own source, which chapter 118 records in
every world.

Every call popped its arguments into a fresh Rust `Vec`, so every call
paid for `malloc` and `free`. Up to eight arguments now go into an array on
the Rust stack.

And every slot read decoded the object's whole header first, matching its
type byte against every kind of object, to answer one question: are this
object's slots values or raw words? The answer is whether the type byte is
below 64. The check is still made on every access, since rule 10 says no
input may panic the machine, but on the header word as it is, and the full
decoding is left for the access that fails. The machine also fetched each
instruction one byte at a time, each byte a checked slot read; it now
checks the code object once and copies the bytes.

Together these took a generic call from 11 µs natively to about 5, with
the same number of steps.

## A cache the fixpoint caught

One change was wrong in a way only the fixpoint could see. The shortcut
past the second `make-instance` dispatch needs to know whether a program
has added a method of its own, and the first version answered by keeping a
copy of the generic function's methods as they were when the file loaded.
The fixpoint, our check that a world rebuilt from its own source is the
same world word for word, generation after generation (chapter 42),
failed: the third generation was three words larger than the second. Bisecting
the changes, one group of files at a time with a script that built three
generations, found the copy. In a warm rebuild the file loads into a world
that already has every method, the one for condition classes included,
which `conditions.lisp` defines later; the copy kept the previous world's
method alive, with its gensyms, whose names grow with each generation. The
methods are now found by their specializers, right after they are defined,
as the initialization functions' already were.

## A profiler for Lisp

After the first round we had no tool that answered the obvious question:
which Lisp functions are the steps spent in? The native profiler cannot
say, because to it every Lisp function is the same loop in `step_here`.
So the machine gained one, behind a cargo feature (`step-profile`) that no
ordinary build turns on. Every 1,009 steps (a prime, so that a loop of a
round number of steps is not caught at the same place each time) it notes
the running function and every function on the stack below it; the first
count is a function's *self* time and the second its *inclusive* time.
Two ignored tests in `crates/quokka-wasm` drive the listener and the
puzzle and print the table.

Its first report was a lesson in reading a profile. Compiling took 44% of
the time, which made no sense for a form like `(+ 1 2)`; the samples came
from building the world at the start of the test, and the counts had to be
cleared once the setup was done. The second report was honest, and showed
that most of a key's steps were generic function calls on output records:
the platform's own code asked a record its parent, its identity, whether it
was on the page, a thousand times a key, on a dozen record classes in turn.
The inline cache of chapter 101 looks at two classes, so nearly every call
took the long path. Those slots are now read by their place, after one
look at the wrapper to check that the place holds the slot, and the
function that dispatches on one argument keys its cache on the class
itself. Smaller things followed from the same table: a frame's records
named no drawing function and walked all sixty-four frames looking for
one; `mapcan` had no fast path for one list; a command's key names were
built as strings on every key. The puzzle's redraw went from 188,185 steps
to 103,271.

The browser measurements of the first round were also too pessimistic. A
page runs its wasm first at a quick tier and recompiles it later, and the
world builds a class's constructor the first time it makes one; measured
after a few dozen keys, a form at the listener took 14 ms and not 90.

## What did it cost?

Rust: a fast path in `slot_at`, `raw_bytes` for fetching instructions, and
`Popped` for arguments, and the release profile. Lisp:
constructors and accessor effective methods in CLOS, single-position
dispatch, the event reader and message writer, and the fixes above. Calls
that take the long way through dispatch, a function with two dispatched
arguments or one called with many classes, cost 13 to 18 more steps than
before, which we accepted.

The typing work after phase 6 added two primitives, `%string-find-chars`
and `%string-copy-chars`, and their answer to rule 9 is now one of those
the primitive table lists: a walk along a string does a fixed chunk and
says where it stopped. The tokenizer's tables are Lisp.

At the end of these two rounds the page spent about 17 ms of the world's
time on a key at the puzzle, four times the target, and about 14 ms on a
form at the listener, half its target. The profile of a key was flat: no
function took more than a tenth of it. What was left was the cost of a
step itself, about 45 ns natively, and the number of records a redraw
makes, for which `docs/design.md` named CLIM's `updating-output`, which
skips a part whose inputs have not changed. Chapter 120's third round
brought a step to about 40 ns and a key to about 14 ms, chapter 130 built
`updating-output` in phase 6, and chapter 121 ends with today's figures
beside their targets.
