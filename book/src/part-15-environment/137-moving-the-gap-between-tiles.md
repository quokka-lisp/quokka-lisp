# Moving the gap between tiles

> *Where this fits.* Since phase 5 a viewer opens in a *tile*, a framed
> part of the screen, and `open-viewer` makes room for a new one by
> splitting the tile with the focus in two (chapter 112). Desktops
> (chapter 134) give each task its own arrangement of tiles. What a split
> could not do was change its mind: the two halves kept the shares they
> were made with. This chapter adds a handle in the gap between two tiles
> that you drag to move the boundary, and shows how the page and the world
> share the work so that the drag is smooth and the new sizes are kept.

*Status: done, step D2 of phase 7 (#337).*

## Too narrow on the right

The request came from using the environment. With the systems of chapter
136 built, a desktop held a listener on the left and, on the right, the
browser, an inspector and a definition editor, each made by splitting the
tile beside it. The listener had half the screen and needed little of it;
the three tiles on the right shared the other half and were cramped. There
was no way to give the right side more room short of closing tiles. Most
window systems have an answer, a bar between two panes that you drag:
Emacs, whose windows are tiles too, lets you drag the border between two
of them, and so does every browser's developer tools.

In Quokka the gap between two tiles is now that bar. Point at the 8 pixels
between the listener and the tiles beside it, and the pointer becomes a
double arrow; press, drag and let go, and the boundary follows. The tiles
keep at least 80 pixels each, so that one cannot be dragged out of sight,
and a split of three parts moves only the two parts beside the handle.
A press on the handle let go without moving changes nothing, and the world
is not told.

## Who moves the tiles?

Where a tile is, and how big, is the world's business: the *surface*, the
tree of tiles on the screen, is a Lisp list in the world (chapter 112),

```lisp
(:split :horizontal (1 listener) (1 (:split :vertical (1 browser) (1 inspector))))
```

with viewers at the leaves and a weight in front of each part. A part's
share of the split is its weight divided by the sum of the weights, so 1
and 1 are halves and 3 and 2 three fifths and two fifths. The world sends
this tree to the page as a `:layout` message, and the page lays it out with
the browser's flexible boxes, each part's weight becoming its CSS
`flex-grow`.

So the obvious design is to send every movement of the pointer to the
world, have it change the weights, and let it send the layout back. We
rejected it. A drag is dozens of movements a second, and every event the
world takes is followed by redisplay, the redrawing of every viewer on the
screen (chapter 96); the boundary would trail the pointer by however long
that takes, for a change that only the page has to show while it happens.

The opposite design keeps the sizes in the page alone. It would be smooth,
and wrong as soon as anything else happened: the world sends the whole
layout again after every split, close and switch of desktop, with the
weights it has, and the tiles would jump back. A reload would lose the
sizes too.

What we built splits the work at the moment you let go. While you drag,
the page moves the two tiles itself, without telling the world anything
(`renderer.js`):

```js
      const move = (moved) => {
        const shift = (vertical ? moved.clientY : moved.clientX) - start;
        before = Math.min(pair - least, Math.max(least, sizes[i - 1] + shift));
        children[i - 1].style.flex = `${before} 1 0`;
        children[i].style.flex = `${pair - before} 1 0`;
      };
```

When you let go, the page sends one event, and the world keeps what it
says. This is how most toolkits handle a drag that the program has to know
the outcome of: the window system shows the movement, and the program is
told once, at the end.

## Pixels as weights

The page's event gives every part's size in pixels,
`(:split-sizes :tiles (12 31) :sizes (322 720))`, and the world makes those
numbers the split's weights. Pixels serve as weights because a weight only
matters relative to the others in its split: 322 and 720 give the same
shares wherever the window is resized to later, and the split goes on
dividing whatever room it has in that proportion.

We considered fractions, 0.31 and 0.69, which read more naturally as
shares. The event reader takes doubles (chapter 110), but every weight
elsewhere is a positive integer, which `define-layout` checks, and the
page's sizes are integers once rounded. Keeping the weights integers meant
nothing that reads a layout had to learn a new kind of number.

The pixels also decide how a drag begins. A split made by `open-viewer`
has weights 1 and 1, a layout template's may be 3 and 2, and the handle
moves pixels. So when you press a handle, the page first turns every
part's weight into its size in pixels, which changes nothing on the
screen, and then moves pixels from one side to the other:

```js
      // For the drag every part's weight is its size in pixels, so that
      // only the two beside the handle move.
      const sizes = children.map(along);
      children.forEach((child, k) => { child.style.flex = `${sizes[k]} 1 0`; });
```

Without that first step, a split of three parts with weights 1, 1 and 1
would have its third part change size as the first two were dragged,
since `flex-grow` shares out the room by the ratio of all the weights.

## Naming a split

The world has to know which split the event is about, and a split has no
name. Records on the page have numbers, and the page names them by number
in every event; a split is not a record, only a list in the layout, made
and remade by the functions that open and close tiles. We could have given
splits numbers. That would have meant every function that builds a layout
keeping them, for the sake of one event.

Tiles do have numbers, and a tile is in only one part of one split. So the
page names the split by the first tile of each of its parts, and the world
looks for the split whose parts begin with those tiles
(`ui-viewers.lisp`):

```lisp
(defun %resize-split (tiles sizes)
  (let ((layout (and (cdr tiles) (eql (length tiles) (length sizes))
                     (%split-with-sizes *surface* tiles sizes))))
    (if layout
        (setq *surface* layout)
        (%relayout (visible-viewers)))))
```

`%split-with-sizes` answers a copy of the surface with the new weights, or
nil when no split matches. That happens if the layout changed between the
press and the release, a tile closed by a form running in the listener
meanwhile, say. The world then sends the page the layout as it has it, and
the drag is undone on the screen, which is better than putting the sizes
on some other split. When it matches, the world sends nothing: the page
shows the sizes already.

The new weights are in the surface, which is in the heap, so they last as
long as the arrangement does. A desktop switched away from and back to
(chapter 134) has them, and so does a world reloaded from its snapshot.
The drag itself is not journalled, any more than a switch of desktop is:
a reload between the drag and the next snapshot comes back with the tiles
as they were.

## What did it cost?

No Rust. In Lisp, an event class, the three functions that find the split
and change its weights, and a line in the command loop; in the page, the
handle and its drag, and five lines of CSS. The handle lies in the gap the
page already left between tiles, with negative margins that take back the
room it would add, so nothing on the screen moved to make space for it.

The test `a_dragged_split_keeps_its_sizes` sends the event as the page
would, finds the weights in the world's surface, does the same for a split
inside a part of another, which leaves the outer one's weights alone, and
checks that an event
naming a split the world does not have is answered with the world's own
layout, and that sizes of 0 or less change nothing.

## What is still missing?

The handle works only with a pointer. The keyboard way, in the WAI-ARIA
pattern for a *window splitter*, is a separator that takes the focus and
moves with the arrow keys; Quokka's page decides the order in which the
keyboard reaches things (chapter 122, #241), and that order does not yet
include separators. A double click that shares a split out evenly
again is not built. The strip of desktops and the command line, docked at
weight 0, have no handle, since they are as high as their contents. And a
layout template's weights are replaced by the first drag, which is what a
person who drags means, though the template itself is left as it was.
