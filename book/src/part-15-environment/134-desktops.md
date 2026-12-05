# Desktops

> *Where this fits.* Chapter 112 put every viewer in a tile of one tree
> of splits, and chapter 126 gave that tree named slots a program opens
> viewers into. With the browser, the definition editor and a package's
> text (chapters 131 to 133), the one screen fills up fast: a listener, a
> browser, two editors and an inspector already crowd it. This chapter
> gives the environment several screens, *desktops*, one per task, and a
> strip at the top to move between them. It is also where an application
> opens, on a desktop of its own (chapter 136).

*Status: done, step C of phase 7 (#326). Starting an application on a
desktop of its own, made from its layout, came with step D (#327,
chapter 136).*

## One screen per task

You are writing a small program in one package and you want to look
something up in another: a function of the system's, a class you defined
last week. On one screen you open the browser beside your work, then an
inspector, and the tiles your program needs get narrower with every
viewer. When you are done looking you close them again, one by one.

A **desktop** keeps each task on a screen of its own. It is a named tree
of viewers, with its zoom and the viewer that has the focus, and you
switch between desktops as between tasks. Switching back finds every tile
where you left it. The idea is *Rooms*, which Austin Henderson and Stuart
Card built for Interlisp-D at Xerox PARC in 1986 (*Rooms: The Use of
Multiple Virtual Workspaces to Reduce Space Contention in a Window-Based
Graphical User Interface*, ACM Transactions on Graphics, 1986). Rooms also
let one window appear in several rooms. We left that out when we chose the
window model (#21), because it was the part of Rooms that made it hard to
say what closing a window does. A viewer in Quokka lives on one desktop,
while an object can be shown in viewers on as many desktops as you like.

The first desktop is called *Desktop 1*, and the `+` on the strip opens
*Desktop 2* with a listener of its own. F8 goes to the next desktop and
Shift-F8 to the one before; each desktop has a button on the strip; and
*Close Desktop*, on the command line, closes the one you are on.

## Switching by saving and loading

Everything the environment knew about the screen was already in five
variables: `*surface*`, the tree; `%zoomed`, the tile zoomed, if any;
`%focused-viewer` and `%command-target`, the viewer with the focus and the
one a command typed on the command line runs on; and `%surface-slots`, the
names of the layout's slots (chapter 126). Every walk of the screen reads
them: the page's layout, F6, Close, Zoom, the slots, the browser looking
for itself before it opens a second copy.

We had two ways to give each desktop its own. The truer one makes a
desktop an object that holds the five, and every reader of `*surface*` a
reader of the current desktop's tree. That touches every walk, and every
walk then takes one more step at every redisplay, to learn something none
of them needs to know: that there are other desktops at all.

The other way keeps the five where they are, as the state of the desktop
being shown, and copies them when the desktop changes. Switching saves the
five into the desktop being left and loads them from the one being shown.
This is how an operating system switches between processes, a *context
switch*: the registers belong to the process that runs, and switching
saves them into the process that stops and loads them from the next one.
A desktop object holds its five only while it is out of sight:

```lisp
(define-command (show-desktop :applies-to desktop :label "Show") (desktop)
  "Show this desktop in place of the one shown."
  (unless (member desktop (desktops))
    (error "~S is not one of the desktops." desktop))
  (%in-command-loop
   (lambda ()
     (let ((current (current-desktop)))
       (unless (eq desktop current)
         (let ((before (visible-viewers)))
           (%save-desktop current)
           (setq %current-desktop desktop
                 *surface* (%desktop-surface desktop)
                 %zoomed (%desktop-zoomed desktop)
                 %focused-viewer nil
                 %command-target (%desktop-target desktop)
                 %surface-slots (%desktop-slots desktop))
           (%relayout before)
           (let ((focus (%desktop-focused desktop))
                 (tiles (%tile-viewers)))
             (when tiles
               (%focus-viewer (if (member focus tiles) focus (car tiles)))))
           (%redraw-desktop-strip))))))
  desktop)
```

Nothing that works on one screen changed. The price is a rule: a desktop
out of sight must never be read through the five, since they hold another
desktop's state. Only `ui-desktops.lisp` reads a desktop's saved copy.

One of the five needed care when it was saved. A click on the strip, or a
command typed on the command line, gives the focus to that docked viewer,
which belongs to no desktop. Our first version saved it as it was, and the
review found that coming back then gave the focus to the first tile, not
the one you had been typing in. The desktop now keeps the tile last used,
which the command target already tracks.

The rest came free from zooming. A zoomed tile hides the others without
changing the tree (chapter 112), and a hidden viewer is not drawn, does
not tick and is marked as gone from the page, so that it is sent whole
when it comes back. `%relayout` does that marking for a zoom, and
`show-desktop` calls it the same way: a viewer on a desktop out of sight
is, to the rest of the system, a viewer a zoom hides.

## The strip

The strip is a viewer docked above the tiles, as the command line is
docked under them, and drawn from ordinary records: a button for each
desktop but the one shown, whose name is in the accent colour, and a `+`
for *New Desktop*. The page learnt nothing new for it. It was one more
part in the vertical split the page is sent (`%shown-layout`), with the
weight 0 that means "as high as its contents".

We first drew it as a row of names and buttons in order. Switching from
*Desktop 1* to *Desktop 2* then sent the page six changes: the first text
became a button, the button became a text, and the two spaces between them
moved, because redisplay matches a fresh drawing with the old one record
by record in order, and the order of kinds had changed (chapter 96). Each
desktop is now drawn in a block keyed by the desktop, as the browser keys
its column by its package (chapter 132), so a desktop's place on the page
is its own, and a switch replaces what is inside two blocks.

The strip draws only when the desktops change, not after every event, as
most viewers do. Every visible viewer is drawn again after every key typed
anywhere, and a strip that changes a few times an hour has no reason to
add to that.

We show the strip even with only one desktop. A strip that appeared only
with a second desktop would save a line of the screen, but nobody would
know desktops exist until they read about them: the `+` is how you find
out.

## The keys

F6 moves between the tiles of a desktop (chapter 122), so we wanted a
neighbouring key for moving between desktops. F7 was the obvious one, and
it is taken: Chrome and Firefox both turn on *caret browsing* with it and
ask about it in a dialog. The keys other systems use for workspaces are
taken too. A browser keeps Ctrl-Tab and Ctrl-PageUp/PageDown, its own keys
for tabs, and a page never sees them. macOS uses Ctrl-arrows to move
between its Spaces, and Ctrl-F6, which Windows gives to moving between the
documents of one application, is one of macOS's keyboard navigation keys.
So desktops are F8 and Shift-F8. Like every key in Quokka they are a
command's `:keys`, and a person can bind them again.

## A desktop made from a layout

`(open-desktop :name "Shop" :layout 'shop-layout)` makes a desktop whose
tree is the template's, every slot empty, and shows it. This is what
starting an application will do in the next step. Without `:layout`, a
new desktop holds a listener, the viewer *Split* puts in a new half.

The design had left one question open about slots: where does a viewer go
that is opened without one? Its rule is "into the slot for its kind if the
desktop has one (an inspector into `:tools`), and otherwise by splitting
the viewer that has the focus". A viewer's class now answers it, through a
generic function whose default is nil:

```lisp
(defgeneric viewer-preferred-slot (viewer))
(defmethod viewer-preferred-slot ((viewer viewer)) nil)
```

The inspector's method answers `:tools`, so on a desktop whose layout has
a `:tools` slot, *Inspect* fills that slot and does not split your work.
Slots belong to their desktop, saved and loaded with the rest, so a slot
named on another desktop is not on the screen, and opening a viewer into
it is the same error as opening one into a slot that does not exist.

## Closing a desktop

*Close Desktop* closes every viewer on the desktop with `close-viewer`, the
generic function an application specialises, and then shows the desktop
before it. A viewer with unsaved work asks first: the command asks the
first question any viewer on the desktop asks with `viewer-close-question`
(chapter 131), such as the definition editor's *Close without installing
the changes to PRICE?*. A desktop whose viewers will not all go stays,
since an application may refuse to close a viewer. The last desktop
cannot be closed, as the last tile cannot, and the command says so when
asked: *the last desktop stays*.

## Across a reload, and after a Stop

The desktops are objects in the heap, so the snapshot the page takes when
the world has been idle a moment (chapter 117) keeps every desktop's tree
and zoom, and a reload shows the desktop that was shown. Switching is an
event, and events are not journalled (#219), so a switch made in the
second before the tab died is lost, as a zoom made then always was.

A Stop abandons whatever forms were running, and each viewer is then told
`viewer-restarted`, so that the listener can put a prompt back under a
form that will never finish. Only the visible viewers used to be told. A
listener on a desktop out of sight may have been running a form as much
as one in sight, so now every viewer on every desktop is told, and the
ones a zoom hides as well, which were missed before for the same reason.

## What did it cost?

No Rust, and nothing in the page. `ui-desktops.lisp` holds the desktop,
switching, opening and closing, the commands and the strip. In the files
that were there, `%shown-layout` docks the strip, `%tile-viewers` leaves it
out, `open-viewer` asks a viewer's preferred slot, and the environment
makes the strip when it starts.

The four new commands that apply to every viewer first made every frame
12% dearer to draw, 5,742 steps to 6,414, measured by the step benchmark
(chapter 114). A frame is drawn again for every visible viewer after every
event, so this was paid at every key. The Lisp profiler showed where: a frame goes through every command its viewer has to find the
ones in its bar, with `mapcan` and a closure, and every button finds its
command by name with `find` and `:key`, which parses its keywords at every
call. Neither cost depended on what the commands did, only on how many
there were, so every command anyone defined made every frame and every
button in the system dearer. Both are now loops written out, as the rule
for code that runs on every call says, and a frame costs 4,708 steps,
less than before the desktops came; a hundred rows with a button each
cost 5% less. Choosing `QUOKKA-UI` in the browser costs 2% more, since the
package has the desktops' thirty-odd definitions to list.

Four tests changed because the screen did: two wrote out a tile's keys,
which now include F8, and two expected the command line to be the only
thing docked.

## What is still missing?

Renaming a desktop is `(setf (desktop-name desktop) "Shop")` in the
listener. A command for it would ask for a name. When desktops were
built, the command line could ask only for a presentation to be clicked;
since chapter 136 it takes typed text too, but there is no *Rename
Desktop* command yet.

A desktop out of sight does not say that it wants you. A form that fails
in a listener on another desktop opens its debugger there, and a
background thread's debugger writes its line in the main listener, which
may be on a desktop you are not looking at. Rooms marked such a room; the
strip could mark its button, and does not yet.
