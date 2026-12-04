# Slots

> *Where this fits.* Chapter 112 put viewers in tiles, a tree of splits
> that `open-viewer` grows by halving the tile with the focus. That is
> enough for a listener and a puzzle beside it, but a program of forms
> wants to say where things go: the list on the left, the card being
> edited on the right, and the right-hand side empty until a card is
> opened. This chapter gives the screen named places, *slots*, that a
> program opens viewers into, and shows how little the tree had to change.

*Status: done, step F of phase 6 (#304). Since phase 7 a layout can be a
desktop of its own (chapter 134); a system that opens its own layout is
step D of phase 7 (#327).*

## A layout of named slots

The Rolodex describes its screen once:

```lisp
(define-layout rolodex-layout ()
  (:side-by-side (:slot :main :weight 3)
                 (:slot :detail :weight 2)))
```

`:side-by-side` and `:one-above-the-other` arrange their parts, which are
slots or more arrangements, and a slot's weight is its share of the room,
three fifths and two fifths here. `(open-layout 'rolodex-layout)` puts the
layout on the screen with every slot empty, and a viewer is opened into a
slot by its name:

```lisp
(open-viewer 'card-list :slot :main)
(open-viewer 'card-editor :card card :slot :detail)
(viewer-in-slot :detail)   ; the editor, or nil
```

A viewer opened into a full slot takes the place of the one there, which
is dropped. If that one held unsaved work, saying so is the program's
business, not the platform's (we decided the same for closing, in #128),
and the Rolodex makes *Edit* not apply while the editor is open, by
asking `viewer-in-slot`. Closing a viewer in a slot leaves the slot empty
again, so the screen keeps its shape.

## An empty slot is a viewer

The question that decided the rest was what an empty slot is. The screen
is a tree, whose leaves are viewers and whose inner nodes are splits,
`(:split :horizontal (3 left) (2 right))`. Every part of the environment
walks that tree: the page draws it, zooming hides all of it but one leaf,
F6 goes from leaf to leaf, Close takes a leaf out, and a reload sends the
whole of it again.

We could have added a third kind of node, a slot that holds a viewer or
nothing, which the page would draw as an empty tile. That is the truer
picture, but each of those walks would have had to learn the new case, and
the page with them. We chose instead to make a slot always hold a viewer:
the one opened into it, or a small viewer of class `empty-slot`, which is
titled with the slot's name and draws *Nothing open*. The tree did not
change at all. What a layout adds is a list beside it, from each slot's
name to the viewer in it, which `open-viewer` with `:slot` reads to find
the leaf to replace.

The cost shows where the empty slot behaves like the viewer it is. It has
a frame with Zoom, Split and Close, and Close must not apply to it, since
closing an empty slot would take the slot away. Close's `:when` now asks
whether the tile is an empty slot, and leaves a reason, as
`viewer-fields-valid-p` does (chapter 124), so its button says *the slot is
empty* when the pointer rests on it, and *the last tile stays* on the only
tile there is, where it used to show its form, `(CONSP *SURFACE*) is
false`.

## Where a layout goes

`open-layout` puts a layout where `open-viewer` puts a viewer, in the half
of the focused tile that a split makes, so the listener the program was
typed into stays. The slots' names are looked up in the most recent layout
opened that has them, so a layout opened twice is filled in its newer
copy, the one just put on the screen.

When we built slots there was only one desktop, so a layout always had to
share the screen with that listener, and putting it beside the focused
tile was the only choice that did not take the listener away. Phase 7 gave
the environment several desktops (chapter 134), and `(open-desktop :layout
'rolodex-layout)` now makes a desktop that is the layout and nothing else,
which is where an application will open. `open-layout` still puts a layout
beside your work, on the desktop you are on, and each desktop keeps its
own slots.

## What did it cost?

No Rust, and nothing in the page. `ui-layouts.lisp` holds `define-layout`,
which checks the description when it is defined, the empty slot,
`open-layout`, the list of slots and `viewer-in-slot`. In
`ui-commands.lisp`, `open-viewer` takes `:slot`, which it keeps from the
viewer's own initargs, and checks the slot before anything is made, in the
process that called it, so that a misspelt slot is an error at the
listener and not in some viewer. `close-viewer` empties a slot instead of
removing it. The test opens a layout beside the listener, finds two empty
slots titled *Main* and *Detail*, weighted three and two, fills one,
replaces what is in it, closes it, and asks for a slot that is not there.
