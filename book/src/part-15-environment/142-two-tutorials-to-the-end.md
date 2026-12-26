# Two tutorials, followed to the end

> *Where this fits.* Phases 5 and 6 each ended when a tutorial ran as
> written (chapters 121 and 129), except for the parts that needed systems,
> commits and export. Chapters 131 to 141 built those. This chapter follows
> both tutorials from the first line to the last, and changes how it is
> done: the test now reads the tutorial itself. You will see how to make the
> examples in a document check themselves, and what that finds which a
> careful copy does not.

*Status: done, step I of phase 7 (#332, #274). Phase 7's gate is met. File
sync (#330), which no tutorial uses, followed it (chapter 143).*

## The copy

The Tower of Hanoi's gate typed the tutorial's program into the listener and
compared the screen with what the tutorial said. The program came from
`tests/tutorials/tower-of-hanoi.lisp`, a copy of the tutorial's code made by
hand, and the answers it expected were written once more in the test. So
there were two of everything, and nothing compared the two. The review after
phase 5 noticed this (#274) and found them still the same.

By the time we came to it the Rolodex's had parted. The tutorial defines its
system with `(:main-view rolodex:card-list)`. The test had
`(:main-view rolodex)`, which names no viewer. It passed, because the test
only exported that system and never started it.

## A document that is its own test

Python has an answer to this in its standard library, a module called
`doctest`. The examples in a function's documentation are written as a conversation with the
interpreter, and `doctest` types what the person typed and compares what
comes back with what the text says. The documentation is the test, so it
cannot fall behind one.

Our tutorials had the right shape for it already, because they were written
for a person to follow. A block of code is one of four things:

1. a program to type in, marked `lisp`;
2. a conversation, where a line starts with a prompt, `HANOI> (solve 3)`,
   and the lines under it are the answer;
3. a command for the command line, `New System hanoi`;
4. what the program just typed prints, such as a warning.

A small script, `scripts/tutorials.mjs`, reads a tutorial into its sections
and tells the four apart by looking at them:

```js
function blockOf({ language, lines }) {
  const text = lines.join("\n");
  if (language === "lisp") return { kind: "program", forms: formsOf(text) };
  if (PROMPT.test(text)) return { kind: "conversation", exchanges: exchangesOf(lines) };
  if (/^[A-Z][a-z]/.test(text) && lines.length === 1) return { kind: "command", text };
  return { kind: "output", text };
}
```

The same script has a `Person`, who sits at the environment and can do what a
person can: type at the prompt, press a button, right-click something and
choose from its menu, install a definition with Cmd-Enter, and read a tile.
It works through the renderer's model (chapter 99), so it needs no browser.
Given a block, it does the obvious thing with it. A program is typed form by
form, a command goes to the command line, and an answer has to be the one
that is printed, to the character. The one exception is the debugger's
message, which names a thread by a number that depends on how many forms you
have typed; there each line has to be present, in order.

What is left for the test to say is what the tutorial says in prose: that
fifteen presses of the right arrow solve the puzzle, that *Zoom* fills the
screen and gives it back. Those checks stand in `scripts/smoke-wasm.mjs`
between the blocks. The hand-made copies are gone, and the other tests that
used them take the program from the tutorial as well.

Our first version of the test had a hole that a review found. It took a
section apart by position, first block, second block, and a third one added
to the text later would have been passed over without a word. So the `Person`
now remembers every block and form it has followed, and the test ends by
asking whether any is left:

```js
  finished() {
    for (const [number, blocks] of this.tutorial) {
      for (const block of blocks) {
        const left = block.kind === "program" ? block.forms.find((_, i) => !this.followed.get(block)?.has(i))
          : this.followed.has(block) ? undefined : JSON.stringify(block);
        if (left !== undefined) this.fail(`nobody followed this, in section ${number}:\n${left}`, "");
      }
    }
  }
```

The same review found a check that could not fail. The test looked for a
card's name in the exported Rolodex, to see that private cards stay at home,
and found none. But an export writes the value of a variable only when the
program asks for it with `save-with-value` (chapter 139), and the tutorial
does not ask, so there would have been no card in the file if private stores
had not worked at all. The test now asks for the value first, and then looks.

We could have gone further and marked the prose, so that a sentence such as
*Forward no longer applies* carried its own check. Tools for that exist, and
they make a text hard to write and hard to read. The prose changes seldom,
and when it does, someone is reading it.

## What the tutorials had wrong

Followed to the letter, the two tutorials were wrong in eight places, not
counting sentences that still called commits and export something to come.
Four had been found by reading (#274), and the other four by the test, or
while writing it:

1. `macroexpand-1` gives two values, and the tutorial showed one. The old
   test read only the line after the form, so it never saw the `T` below it.
2. The debugger prints the error on the same line as *debugger invoked on*,
   and the Rolodex showed it on the next.
3. *Choose* Function *under* Add a definition, said the Tower of Hanoi. The
   browser never got such a menu; it has a button, *Add Definition*.
4. *This is the debugger, which you met in the Tower of Hanoi tutorial*, said
   the Rolodex. You do not meet it there.

The first two are the kind only a machine finds. The other two were found by
having to write down, for each sentence, which button to press.

Of the four found by reading, one was plain untruth: `draw-rectangle*` has
no version without a star here. One was *Try next*, which offered a sound on
every move, and Quokka has no sound yet. The tutorial now says so for both.
The last two we mended in the system.

## A list dropped into code

Section 2 of the Tower of Hanoi tells you to drag the answer of `(solve 3)`
into an editor, and said *It is the same list*. What arrived was the list as
it prints:

```text
(length ((0 . 2) (0 . 1) (2 . 1) ...))
```

Run that, and Lisp takes `((0 . 2) (0 . 1) ...)` for a call of a function
named `(0 . 2)`. It is the oldest confusion in Lisp: a list written in a
program is a call, unless it is quoted. The text was right and the place it
went to was not considered.

An editor of Lisp holds code. So what is dropped into one is now written as
code that gives the object back, which for a list or a symbol means a quote
in front, except that a symbol dropped just after an opening parenthesis is
the name of what is called and stays as it is:

```lisp
(defun %evaluates-to-another-p (object)
  (or (consp object)
      (and object (symbolp object) (not (eq object t)) (not (keywordp object)))))
```

A number, a string or a keyword evaluates to itself and gets no quote. A list
dropped just after a quote you typed yourself gets no second one, and the
command line and the fields of a form, which hold no Lisp, get the plain
text. One case we leave to you: dropped into the middle of a list that is
quoted already, the new one still gets a quote, which you have to delete. The
editor would have to know that it is inside a quoted list, and a macro may
quote its arguments without saying so.

## A number in the inspector

*Inspect shows `3`*, said the tutorial about a disk. The inspector showed
this:

```text
3
(integer 0 4611686018427387903)
type             (INTEGER 0 4611686018427387903)
```

This is what `type-of` answers for 3, in SBCL as in Quokka, and it is
correct: 3 is one of the integers from 0 to the largest fixnum. As the first
thing a beginner sees on inspecting a disk it is a wall. SBCL's own
inspector does not print it either; it says *The object is an ATOM* and
shows the 3. Ours now shows `3` and *a fixnum*, and no table, because a
number has no parts to list.

## What did it cost?

A few lines of Lisp, for the quote and the number, and nothing in the
machine. The two gates in the smoke test became shorter by a quarter, since
every form and most of the expected answers went out of them, and
`tutorials.mjs` is new and about as long as one of them was. For that they
now go on to the end: they commit, roll back, start the application on a
desktop of its own, export it, open the exported page's world and press a
key in it.

Following the tutorials in order also gave back something the old test had
to work round. It typed the whole Rolodex first and then tried section 2's
examples, and by then a card was shown by its name and no longer as
`#<CARD Ada Lovelace>`, since section 5 changes how a card looks. So the old
test expected an answer the tutorial does not print. In order, each answer
is what a reader sees at that point.

## What is still missing?

The pictures in the tutorials are drawn by hand and nothing checks them. *Try
next* is not followed; we tried two of its exercises once, by hand. The test
reads the third tutorial, Quokka Hop, not at all, and that is phase 8's gate.
The test of the exported Rolodex does not close the page and open it again;
chapter 144 does, with a program of its own.
