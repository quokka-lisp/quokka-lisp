# The renderer

> *Where this fits.* Chapter 96 built output records and the messages that
> describe them, and tested them by reading the messages as text. This
> chapter is the page's half: a small program that turns messages into the
> browser's document and the person's keys into events. It is the first
> JavaScript in Quokka that does more than run slices, and the place where
> the rule "Rust or JavaScript only for what Lisp cannot do" is easiest to
> break.

*Status: done, issue #140, step F of phase 4. Chapters 112, 113 and 119
changed how a viewer is framed, where the theme lives and how an editor
holding Lisp is drawn; this chapter tells both what is there now and what
was there first.*

## What the renderer may decide

Almost nothing. The renderer draws what it is told, where it is told, in
the colours the theme gives the names it is sent. It does not know what a
listener is, what Enter means or where a viewer goes. Everything a person
might want to change is in the world, by rule 1, and the renderer is the
part a person cannot change from inside the world: it is in the page, not
in the image. So every question about the screen is first asked of the
world, and the renderer gets only what the world cannot do itself, which is
to touch the browser.

That leaves three files at the centre of `crates/quokka-wasm/www/`.
`sexp.js` is a small reader and printer for the protocol's S-expressions.
`renderer.js` holds a model and a view. And `index.html` is the host: it
loads the world, starts the environment, and runs slices while the world
has work to do. Later chapters put more beside them: `delimiters.js`, which
finds the delimiters in an editor that holds Lisp (chapter 119), and
`worlds.js`, where the page keeps its worlds (chapter 117).

## A model that knows no browser

The renderer is split in two so that most of it can be tested without a
browser. The **model** applies messages to a tree of plain JavaScript
objects, one for each record the page has, kept in a map by the record's
number:

```js
      case "remove": {
        const node = this.nodes.get(args[0]);
        if (!node) return;
        if (node.parent) {
          const siblings = node.parent.children;
          siblings.splice(siblings.indexOf(node), 1);
        }
        this.forget(node);
        this.notify("remove", node);
        break;
      }
```

The **view** listens to the model and changes the one element each change
is about: a text record is a `<span>`, a block a `<div>`, a tile a
`<section>` with its frame a `<header>`, a split a flexible box whose
children's weights are their `flex`. A tile is the box a viewer is shown
in. It holds the viewer's frame, the title and a command bar of buttons,
and then the viewer's own records, and the frame is drawn by Lisp like
anything else, by the generic function `display-viewer-frame` (chapter
112). So the page draws a frame's title and buttons as it draws any text
and any button, and changing how tiles look is a method in the world. When
this chapter was written the page drew the frame itself: a viewer was a
`<section>` with a `<header>` that the page filled from the viewer's
`:title` property, and a frame could look only one way, the page's.
Chapter 112 moved it into the world when the command bar, which lives in
the frame, needed it there.

A message the renderer does not understand is skipped and the rest of its
batch still applies, so an older page can show a newer world without
failing.

A message is one thing; the text it arrives in is another. Each turn of
the page's loop takes everything the world has sent since the last,
any number of batches, and the page reads and applies them one at a time.
Text the page cannot read at all, a batch cut off in the middle or one
nested deeper than the browser's stack allows, leaves the batches before
it applied, and the page then sends `(:resend)`, which makes the world
send its theme and a `:reset` of the whole surface. The world does not
restart its viewers for that, since only the page lost anything; the
listener's form, if one is running, goes on. At first the page read every
batch before it applied any, and the review after phase 5 found what that
cost: a good `:reset` followed by a cut-off batch left an empty screen, out
of step with the world's records, and nothing asked the world to send
again.

Because the model knows no browser, it runs in Node. `scripts/smoke-wasm.mjs`
loads a real world into the WASM machine, starts the environment, types
into the listener by posting events, and asks the model to print the
screen as text. That printout is the "text-dump renderer" the design's
testing table asked for, and the test compares it with the whole screen:

```text
== Listener == {Upload File} {-Zoom-} {Split} {-Close-}
CL-USER> [(defun twice (x) (* 3 x))]
~TWICE~
edited · ran again below
CL-USER> [(twice 21)]
42
CL-USER> [(defun twice (x) (* 3 x))]
↑ from 2 forms up
TWICE
CL-USER> [(twice 21)]
63
CL-USER> []

Command: []
```

Brackets are editors and tildes are struck-out text. The first line is the
tile's frame, the title between equals signs and the command bar's buttons
in braces, with dashes when a command does not apply; the last is the
command line under the tiles (chapter 112). When this chapter was written
the first line was only `== Listener ==` and the screen ended at the empty
editor. Chapter 98 is the story of that screen.

## Editing in the browser

An editor is a `<textarea>` that grows with its text. The browser does the
editing: the caret, selection, copy and paste, an input method for Japanese,
a screen reader. Every change is sent to the world as an event, so the world
always knows what the editor holds. The first says the whole text and the
selection, `(:edit :target 17 :text "(+ 1 2" :start 6 :end 6 :number 1)`,
and each after it only what changed since the one before. When this chapter
was written every event said the whole text, and chapter 114 tells why that
had to end. We chose a
`<textarea>` over `contenteditable`, the browser's other way of editing
text, because its caret and selection are the same in every engine. The
price is that a text area cannot colour single characters. When this
chapter was written we accepted that its text was all one colour and
expected coloured code to wait for a new editor in phase 6, behind the same
`:editor` kind. It came in phase 5 and without a new editor. Since chapter
119 an editor that holds Lisp has a layer behind its text area that draws
the same text, in the same font and at the same places, with a delimiter
that has no partner, and the pair at the caret, in colour. The text area's
own text is transparent, so you see the layer through it, and it stays
what you type into, with the browser's caret, selection and input methods.

Keys are harder. When you press Enter in the listener, the world decides
whether that runs the form or starts a new line, but the browser has to
know *at once*, before the key event returns, whether to insert the
newline. The world is in another part of the page's work and answers only
after a slice. So the world tells the renderer in advance which keys it
wants: each editor carries a key table, `("Enter" "Meta+Enter"
"Control+Enter")` for a form in the listener, and the renderer stops the
browser's own action for exactly those keys and sends them as events.

```js
    area.addEventListener("keydown", (event) => {
      // An Enter that confirms an input method's composition is the
      // browser's, as the rest of input methods are (decision 5).
      if (event.isComposing || event.keyCode === 229) return;
      ...
      if (wantsKey(node.props.keys, event, area)) {
        event.preventDefault();
        this.post(keyEvent(node.id, event, area));
      }
    });
```

Shift-Enter is not in the table, so it makes a new line as a text area
always does. A key event carries the caret's place too, since the person may
have moved it with the arrow keys after the last edit, and an Enter that
inserts a newline must insert it there.

`wantsKey` compares the key's name, such as `Meta+Enter`, with the table's
entries. At first the handler did only that, with
`keys.includes(keyName(event))`, after the check for an input method.
Later chapters added what the `...` leaves out and what `wantsKey` checks.
An entry may
carry a condition on the caret that the page checks itself, since it
cannot ask the world first: the listener's history takes
`("ArrowUp" :caret :first-line)` only on the editor's first line, so that
elsewhere the arrow moves the caret as usual (chapter 119). A field of one
line takes no Enter (chapter 124), and Escape before Tab leaves an editor
whose Tab completes a name (chapter 122).

## The theme

The world sends names and never CSS. What colour a name such as `:coral`
is, is the theme's business, and the theme is a Lisp object: a structure in
`ui-themes.lisp` holding each ink as `(name light dark)`, a colour for a
light screen and one for a dark one, and the looks of a few named roles.
The world sends it to the page as data, `(:theme ...)`, before every
`:reset`. The page turns each ink into a CSS variable, `--q-coral`, set to
the light or the dark colour as the theme's scheme says, or as the
person's system prefers, and into the class `q-ink-coral` that a record
with that ink is given (chapter 113). Quokka's own theme takes its colours
from the brand palette in `assets/README.md`: cream and brown in the light
theme, dark teal and cream in the dark.

A text style becomes classes, `q-family-fixed`, `q-face-bold`. A few
properties name a way of laying out or marking text, never a measurement:
`:layout :row` sets a block's children side by side, which is how the
listener's prompt sits in front of its form, and the listener's own
`:strike`, `:note` and `:bar` mark struck results, small notes and printed
output. Those three are the theme's roles, so how a note looks is the
theme's too.

When this chapter was written the theme was the page's own style sheet,
which gave every ink its two colours. No program could reach it there, so
nobody could define an ink of their own, and chapter 113 made the theme a
Lisp object so that a program can.

## The page

`index.html` is the environment now, and the dev console the browser build
has had since phase 0 moved to `console.html`, unchanged, because a page that evaluates a
line with no renderer at all is still the quickest check that the browser
build works. The environment page runs slices while the world has work,
sizing each from how long the last one took, hands the messages to the
view, and stops when the world is idle; a key or an edit posts an event and
starts it again. Its Stop button, and Cmd-period, interrupt a form that
will not end.

A form after `#` in the address is typed into the listener and entered, as
a person would: the page sets the focused editor's text, sends the input
event the browser would send, and presses Enter. `scripts/smoke-browser.sh`
loads both pages that way in a headless Chrome and looks for the answer in
each document.

## What did it cost?

Two small JavaScript modules and the page's style sheet, and no Rust.
Testing in a real browser found one problem the tests could not: the
browser kept old copies of `renderer.js` while we changed it, because the
development server sends no caching headers, so the preview configuration
in `.claude/launch.json` serves the page with caching off.
