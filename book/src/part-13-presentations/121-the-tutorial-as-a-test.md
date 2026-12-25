# The tutorial as a test

> *Where this fits.* Since the review after phase 4 (#144, #156; chapter 103), each
> phase from 5 on ends at a tutorial that runs as written,
> and phase 5's is the Tower of Hanoi: a program a newcomer types into the
> listener to solve the puzzle and show it in a tile with Back and Forward
> buttons. Chapters 104 to 120 built what it stands on. This chapter turns
> the tutorial into a test, and builds the four things the tutorial claimed
> and the system did not yet do. Along the way it shows how to keep the
> records on the page when the drawing behind them changes order, and what a
> world must write down so that reloading the browser tab loses nothing you
> saw.

*Status: done, issue #210. Phase 5's gate is met (2 Dec 2026). Its second-last
section gathers the phase's speed figures as they are now.*

## Reading the tutorial as a list of claims

A tutorial says two kinds of thing. Some sentences are code to type, and
those either run or they do not. The others say what the screen does as a
result: "the prompt changes to `HANOI> `", "Back does not apply yet, so it
is drawn dashed", "after one move is one disk". A test that only ran the code
would pass while the tutorial lied about the screen, so we went through the
tutorial sentence by sentence and wrote down every claim of the second kind
with what the system did.

Most of them held already, and were tested piece by piece in
`crates/quokka-wasm/src/unit/lib.rs`. Three sections asked for things that
are not phase 5's at all: section 1 makes the program a *system* with a
command, section 2 adds definitions through a browser, and section 9 commits
from a history viewer and exports a web page. Systems, the browser and the
history viewer are the environment proper, which the roadmap put in phase 8
when the tutorials became gates (#156) and in phase 7 since #323, and the
gate says "minus export" for the last. So in phase 5 the program is typed into the listener, starting with
the `defpackage` and then `(in-package :hanoi)`, and the tutorial now says so
in a note at its head.

That left five claims that did not hold:

1. "After one move is one disk": a move sent a peg and the disk again.
2. `:minimum-size 320 220` was defined, and nothing read it.
3. A result in the listener could not be dragged into an editor.
4. "Quokka knows which function drew which part of the screen, so when you
   install a new `draw-disk` it redraws the viewers it drew."
5. "Reload the tab and the listener is as it was", the gate's second half,
   had never been tried end to end.

The fourth turned out to be the tutorial describing the wrong mechanism.
Every record does keep the function that drew it (chapter 96), but that is
for asking *which code made this?* and opening it (chapter 118), not for
redrawing. The Hanoi viewer redraws after every command, and the form that
redefines `draw-disk` is followed by a redraw like any other, so the screen
does what the tutorial says. A viewer declared with `:display-time nil` is
one whose program redraws it itself, and redrawing it behind the program's
back would break that promise. We corrected the sentence. The other four
needed building.

## One move, one disk

Chapter 111 described how a viewer is redrawn. `display-viewer` draws the
whole picture again into fresh records, and *reconciliation* compares them
with the records on the page, keeping the old record's number wherever a
fresh one can stand for it, so that the page is told only what differs.
Until now, a fresh record could stand for the old record in the same place,
if both were of the same class, or for an old record with the same key, if
the program had given keys.

The Tower of Hanoi's picture is a base, then for each peg its stick and its
disks from the bottom up. The first move of four disks takes the smallest
from the top of the first peg to the middle one:

```
before:  base  peg0  d4 d3 d2 d1  peg1        peg2
after:   base  peg0  d4 d3 d2     peg1  d1    peg2
```

Matching by place, the fresh `peg1` was compared with the old `d1`, a
presentation and not a shape, so it matched nothing, and from there on
everything was taken away and drawn anew. The fix has two parts.

The first is to let records say who they are. A presentation already does:
it stands for an object, the disk's number, so two presentations of the same
type and the same object are the same thing on the screen, wherever they
are. This is how CLIM's `updating-output` recognises output, by a unique id
compared with `eql`. We compare the objects with `eql` and not `equal`,
because `equal` would walk a large list, and a circular one forever. The
records that do not say who they are are matched in order with old records
of their own class, skipping the rest, so that `peg1` passes over `d1` and
finds the old `peg1`.

Both searches start where the last match of their own kind left off, since
nearly every drawing puts its records in the order it put them last time:
each is then found at the first place tried, and matching a hundred
children costs about a hundred comparisons. An old record once matched is
marked in a vector indexed by its place, so asking whether it is taken is
one step. Only a record that really moved, or a new one, searches further,
to the end and then round from the front.

We did not start that way. The first version searched for every identified
record from the front of the old children, and asked of each candidate
whether a list of the records already matched held it. With four disks
nobody noticed; with a hundred rows, each a presentation, it was quadratic,
and the review after phase 5 measured a key at such a list at 487 ms in the
browser, and 1,590 ms when each row also had a button, against phase 6's
target of 50 ms for exactly that (#231). The same fix found a second square
hiding behind the first: every survivor was taken out of the fresh tree it
was drawn in by shifting the rest of that tree's children down, although
the fresh tree is thrown away. Now only its parent is cleared, and the
fresh tree's children are emptied once at the end. A hundred presented rows
went from 7.2 million steps a redisplay to 3.2 million, and with a button
on each from 27.9 million to 4.6 million (`redisplay-100-rows` and
`redisplay-100-button-rows` in the step benchmark). The rest is the cost of
making each row's records, which is linear, and is still above the target
for a list that draws every row; chapter 130 met it for a list that uses
`updating-output`.

The second part is the order. After matching, the fresh records are in the
order the drawing wants, and each knows the place its old record had:

```
places:  0  1  2 3 4  6  5  7
```

Moving every record whose number is out of place would move both `peg1`
and `d1`. The fewest moves keep the longest run of records, not necessarily
next to each other, whose old places rise from left to right, since those
are already in the right order among themselves, and move the rest. That
run is the **longest increasing subsequence**, a classic problem. Vue 3 uses
it to decide which of a node's children to move. It is found in
*n* log *n* steps by *patience sorting*, named after the card game it
resembles (Knuth, *The Art of Computer Programming*, volume 3, 5.1.4):

```lisp
(dotimes (i count)
  (let ((p (aref place i)))
    (when p
      (let ((low 0) (high found))
        (do () ((>= low high))
          (let ((middle (%quotient (+ low high) 2)))
            (if (< (aref place (aref tails middle)) p)
                (setq low (+ middle 1))
                (setq high middle))))
        (when (> low 0) (setf (aref before i) (aref tails (- low 1))))
        (setf (aref tails low) i)
        (when (= low found) (setq found (+ found 1)))))))
```

`tails` holds, for each length a rising run has reached, the index of the
smallest place such a run ends in. Each new place either extends the
longest run or improves the end of a shorter one, found by binary search,
and `before` links each place to the one ahead of it in its run, so the
longest run is read back from its end. In the usual case nothing moved and
the places already rise, which `%staying` checks first.

In this example two runs are equally long, one leaving out `peg1` and one
leaving out `d1`, and patience sorting keeps the disk and moves the peg. The
page is told the disk's new coordinates and that the peg moved, which is one
disk's worth of change. Some record had to move: the page paints SVG in
document order, so a disk placed before its peg would be painted under the
stick.

The first version cost a key at the puzzle 10% more steps than before,
although the page now had far less to do. The profiler showed the binary
search calling `ash` to halve a number, and `ash` has no fast path for small
integers: it works out the integer's length in bits and a power of two,
forty times the cost of `%quotient`, the machine's own division. With that,
and with each match's old place recorded while matching instead of searched
for afterwards, a key cost 0.8% more steps than before step I, when
chapter 120 had left it at about 205,000, and a redraw of an unchanged
picture stayed within its baseline.

## A tile's smallest size, and a result dragged into the form

`define-viewer`'s `:minimum-size` becomes a method on `viewer-minimum-size`,
which nothing asked. Now a tile carries the answer as a property, and the
page gives the tile's element a CSS minimum width and height. The tiles are
CSS flex items, so a split beside a tile that cannot shrink
further shrinks the other side instead. Dragging a border between tiles is
the window manager's, in phase 7, and will read the same property.

Dragging a result into an editor is a little conversation between the page
and the world, because only the world has the object. The page makes every
presentation outside a drawing draggable, and an editor accepts a drop by
posting an event that names the editor, the presentation and the caret:

```
(:drop :target 31 :source 27 :start 7)
```

The world writes the object there as `prin1` prints it, read in the
editor's package, so that `(solve 3)`'s list dropped into a form reads back
as the same list. A list or a symbol gets a quote in front, since what is in
the editor is code; at first it did not, and chapter 142 tells what came of
that. A space goes on either side where the text would otherwise run into a
token, so that a list dropped after `(length` gives
`(length '((0 . 2) ...))` and not `(length'((0 . 2) ...))`. An object with no
readable printing comes out as `#<...>`. Refusing it would be the other
choice, but it would leave the person wondering why nothing happened, and
the reader's complaint says it plainly. The disks cannot be dragged yet: the
browser drags HTML elements, and the picture is SVG.

## The listener as it was

Chapter 117 made a world keep itself: a snapshot of the whole heap is taken
once the world has been idle for a second and a half (or, since #221, at
the latest half a minute after its first change), and between
snapshots, as it was built in phase 5, two journals recorded every
definition installed and every transaction of a journalled store. We tried the gate's second half in the
browser. A reload after a snapshot showed the listener exactly as it had
been. A reload a few tenths of a second after a form brought the form's
definition back, since the definitions journal had it, but not the form
itself, its output or its value: the snapshot was older, and nothing had
recorded what the listener showed.

We considered three ways to close the gap. The page could take a snapshot as
the tab closes, but a snapshot is several megabytes written through an
asynchronous file API, and the browser gives no guarantee that it finishes
during a page's last moments. The listener could journal every form and
evaluate them all again on replay, but a form may do things that are
already in the data journal, and evaluating it again would add the same card
twice. So we chose a third journal that records what the listener *showed*:
each finished entry as text, five strings, the package it ran in and the
one it left, the form, what it printed, and its values as printed.

```lisp
(prin1-to-string
 (list (and before (package-name before))
       (and after (package-name after))
       (listener-entry-ran entry)
       (%records-text (listener-entry-output entry))
       (%records-text (listener-entry-values entry))))
```

Replay put each such entry back above the form waiting at the bottom and
evaluated nothing, and the prompt at the bottom was drawn in the package the
last entry left. Like the other two journals, its entries carried the
world's sequence number, so replay merged all three in the order they were
written, and skipped what the snapshot already held. The cost was that a
value came back as text and not as a presentation: the objects themselves
were gone, and right-clicking one no longer offered *Inspect*. The text was
what the person saw, which is what the gate asked for.

It was not what the world held, though. The review after phase 5 found that
a `(setq *x* 2)` came back on the screen with its value while `*x*` was
still 1, because only definitions were replayed (#220). Phase 6 chose the
second of the three ways after all, with the answer to its objection: every
form the listener finishes is journalled with the answers the host gave it
and evaluated again, and a transaction made inside a form is no longer
written to the data journal as well. Chapter 117 tells how. The entry keeps
the text it showed, so the screen still comes back as it was, and values
still come back as text.

## The test

`scripts/smoke-wasm.mjs`, which runs the browser bundle in Node with the
renderer's model and writes the screen out as text (chapter 99), walks the
tutorial in order. As built in this step it typed a copy of the tutorial's
code, kept in a file of its own, into the listener form by form; since
chapter 142 it reads the tutorial itself, and goes on to the systems, commits
and export that phase 5 left out. In phase 5 it checked, in order:

1. The prompt becomes `HANOI> `.
2. `(solve 3)`, `(length (solve 10))`, `(car (last (positions 3)))` and the
   `macroexpand-1` answer what the tutorial prints.
3. `open-viewer` answers `#<HANOI-VIEWER Tower of Hanoi · move 0 of 15>`,
   and the tile has the focus, with Back drawn as not applying.
4. Fifteen right arrows solve the puzzle, and a sixteenth does nothing.
5. *Step Forward* typed at the command line says why it does not apply.
6. Seven clicks on Back reach move 8, with three disks on the middle peg.
7. Zoom fills the screen, and a second Zoom gives it back unchanged.
8. The shaded `draw-disk` typed into the listener redraws the tile at move
   8, the disks in four shades of teal.

The pegs are read off the screen by a small function that works out each
disk's number from its width, which the tutorial's arithmetic fixes, so the
test sees the puzzle as a person would. One transcript in the tutorial was
wrong: the `macroexpand-1` result is printed on one line, because Quokka
has no pretty printer yet. We corrected the tutorial.

## What did it cost?

Rust: nothing. Lisp: the matching and `%staying` in `ui-viewers.lisp`, the
drop in `ui-editing.lisp`, the listener journal in `listener.lisp` and
`journals.lisp`. JavaScript: dragging and dropping in `renderer.js`, the
minimum size, and the page keeping three journals where it kept two. A key
at the puzzle cost 0.8% more steps of Lisp, for far fewer changes sent to
the page.

## Phase 5's speed, as it stands

Phase 5 set itself speed targets after the review that followed phase 4
(chapter 101, #169), and chapters 112, 114, 115 and 120 each give the
figures of their own step, which were right on the day and have moved
since. This section gathers them as they are now. The step counts are
from the step benchmark of 4 December 2026 (`tests/steps/baseline.txt`),
which a test holds, so they are exact and current. A time in the browser
cannot be held by a test, so the times below are the last ones measured,
in chapter 120's round on 1 December 2026, and nobody has measured them
since. To turn one into the other, the browser runs about eighteen million
steps a second (chapter 130).

| | first measured | now | target |
| --- | --- | --- | --- |
| a generic function call, one argument | 1,446 steps (chapter 101) | 132 steps | 100 steps |
| `make-instance` of a class with one slot | 11,193 steps (chapter 101) | 641 steps | 500 steps |
| a reader accessor | 2,079 steps (chapter 101) | 145 steps | |
| a setf accessor | 630 steps (chapter 114) | 166 steps | |
| `slot-value` | 643 steps (chapter 101) | 164 steps | |
| `make-instance` of a text record | about 21,500 steps (chapter 101) | 1,656 steps | |
| a redraw of the puzzle's picture | 389,711 steps (chapter 114) | 101,178 steps | |
| a key at a list of a hundred rows, a button on each | 27.9 million steps (this chapter) | 4.8 million steps, 0.58 million with `updating-output` (chapter 130) | 50 ms, about 0.9 million steps |
| a key at the Hanoi puzzle, in the browser | about 290 ms (chapter 112) | about 14 ms, 8.3 ms natively (chapter 120) | 4 ms |
| a form at the listener, in the browser | about 90 ms, measured cold (chapter 114) | about 13 ms, 9.7 ms natively (chapter 120) | 30 ms |

Two of the targets are met: a form at the listener, and a list of a hundred
rows when the list uses `updating-output`. Three are missed: the generic
call, `make-instance`, and a key at the puzzle, which was still more than
three times its target when last measured. Phase 5's gate was met with
those three still above their targets; they carried into phase 6 on #169,
and phase 6 ended with them still missed. `make-instance` is fifteen steps
dearer than the 626 it cost at the gate, and `slot-value` is dearer than the 143 that chapter 101
reached because of the slot protocol, as chapter 115 tells. A key at the
puzzle has no line in the step benchmark; the profiler counted about
205,000 steps for it after chapter 120, and this chapter added 0.8%.

## What is still missing?

This gate excluded what phase 7 has built since: systems, the browser, the
history viewer and export, which chapter 142 adds. A disk in the picture
cannot be dragged. A border between
tiles cannot be dragged yet, though the minimum size is ready for it. The
listener journal brings back values as text. And the walk through the
tutorial runs against the renderer's model in Node, not the page itself: the
headless Chrome check (chapter 99) still loads only a form in the address,
and the reload was tried by hand in a browser and in a unit test with the
journals a page would keep.
