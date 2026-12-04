# Events are objects

> *Where this fits.* Chapter 112 made commands into buttons, keys and menu
> entries, and chapter 110 taught the page to send pointer presses, raw
> keys and frames. Every event still went to one method that took it apart
> with `case`, and the platform kept some events for itself. This chapter
> gives each kind of event a class, lets a viewer handle the ones it wants
> by methods, and makes those methods the way the page learns what to send.
> It also makes every part of the screen reachable from the keyboard.
> Phase 6's fields, which a person moves between with Tab, need both.

*Status: done, step B3 of phase 6 (#242, #241).*

## What a viewer could not decide

Through phase 5 an event was one structure with a `kind`, and a viewer had
one `viewer-input` method that read it:

```lisp
(defmethod viewer-input ((game hop-game) event)
  (case (event-kind event)
    (:key-down ...)
    (:key-up ...)))
```

The platform looked at each event before the viewer did. A right press
opened the platform's menu and stopped there, so a game could not use the
right button. A resize was noted in the tile and went no further, so a
viewer could not learn its own size. A click, a drop and the keys that
help you type in a Lisp editor were all decided before the viewer was
asked. And a viewer that wanted every key said so with an option,
`:raw-keys t`, in a second place from the method that used them. The review
after phase 5 (#211) listed these as one finding: the platform made
decisions that belonged to the program, against the design's rule of
mechanism and not policy.

## A class for each kind of event

We decided that an event is an instance of a small class, and that a
viewer handles the kinds it wants with methods specialised on the event's
class:

```lisp
(defmethod viewer-input ((game hop-game) (event key-down))
  (unless (event-repeat-p event)
    (pushnew (event-position event) (held-keys game)))
  t)

(defmethod viewer-input ((game hop-game) (event key-up))
  (setf (held-keys game) (remove (event-position event) (held-keys game)))
  t)
```

This is how CLIM does it, with its `handle-event`, and it is *multiple
dispatch*: CLOS chooses the method by the classes of both arguments, the
viewer and the event, so the `case` is gone and the choice is the generic
function's (chapter 74). The classes are few. `key-press` is a key the
world asked for by name, through an editor's key table or a command's
key, and `key-down` and `key-up` are every key as it goes down and up.
`pointer-press`, `pointer-release` and `pointer-move` share `pointer-event`,
and `click`, `edit`, `editor-point`, `drop` and `resize` stand alone.
`keyboard-event`, `pointer-event` and `event` above them let one method
take a whole family.

The viewer is now asked first, for every event. Its method answers true if
it used the event, and false to leave it to the platform, which then does
what it did before: a button's action, its menu on a right press, a
presentation dropped into an editor, completion on Tab, a command's key. A
viewer that wants its own handling and the platform's as well calls
`call-next-method`, whose default answers false. A game that takes the
right button answers true, and the platform's menu never opens.

Two states of the platform still come first. While a completion list is
open, its keys are the list's, since Enter there accepts a name and must
not run the form. And while a command typed at the command line waits for
an argument, the next left press supplies it. Both are things the person
started and is in the middle of, so they are not the viewer's to see. What
the page reports is also recorded before anyone is asked: an editor's new
text on `edit`, and a tile's size on `resize`, so that a viewer's `resize`
method can read its size with `viewer-size`.

## The methods tell the page

The page cannot wait for the world's answer. It must decide in the instant
of a key whether to stop the browser from acting on it, and it must not
send the pointer's movement, dozens of events a second, to a viewer that
ignores it. So the page has to know in advance which events a viewer
wants. In phase 5 the `:raw-keys` option told it, and the method said what
to do with the keys; two places had to agree.

Now the methods are the only place. When a tile's frame is drawn, the
platform asks CLOS which methods of `viewer-input` would apply to this
viewer and a `key-down`, a `key-up` and a `pointer-move`, with
`compute-applicable-methods`, and the tile announces the kinds for which
there is one besides the default:

```lisp
(dolist (entry %event-prototypes)
  (when (some (lambda (method) (not (member method %default-input-methods)))
              (compute-applicable-methods #'viewer-input (list viewer (cdr entry))))
    (push (car entry) wanted)))
```

A method on `keyboard-event` counts for both keys, and a method on `event`,
or on no class at all, asks for everything, which is what such a method
says. The answer is kept for each class and worked out again when a method
of `viewer-input` is added or removed, which gives the generic function a
new list of methods, or when a class changes, which moves the dispatch
epoch of chapter 120. Redefinition, inheritance, `:around` methods and a
restored snapshot need nothing new, because they already work for every
generic function.

The page reads the tile's `:events` and sends it every key, unless an editor
in it has the focus, and the pointer's movement, at most once an animation
frame. A raw key the viewer does not use runs a command bound to it, which
the old raw keys never did.

We considered two other designs. One kept the single method with its
`case` and added a `define-viewer` option saying what to send, which is the
two places again. The other was a macro, `define-event-handler`, with a
table of its own; it reads as clearly as methods do, but it is a second
dispatch mechanism to keep right across redefinition, beside the one CLOS
already keeps. The cost of the one we chose is a `make-instance` for each
event, about six hundred steps, where a key at the Tower of Hanoi takes some
two hundred thousand, and rewriting every `viewer-input` method written so
far once: the listener's, the command line's, the inspector's, the tests'
and the Quokka Hop tutorial's.

## Three more things a viewer decides

The review had found three other things a viewer could not choose, and
they came with this step. A viewer can read its tile's size, as above. A
theme carries a scheme, `:light`, `:dark` or `:auto`, so that a world can
choose its colours instead of the browser's preference choosing for it.
And while a viewer draws, `*package*` is the package its class is named in
(`viewer-package`), so that a Rolodex prints `card` and not
`rolodex::card`. The inspector, which shows a person's objects rather than
its own, draws in the command loop's package instead.

## The keyboard alone

The design's first rule for input is that keys and the mouse are both ways
of giving commands, so either can do everything. After phase 5 the keyboard
could not move the focus to another tile, could not leave a Lisp editor,
where Tab completes a name, and could not open a presentation's menu. Off a
Mac it could not even stop a computation, since Stop was Cmd-. alone
(#241).

The fixes are small, and most of them are commands, so that a person can
bind them to other keys. *Next Tile* and *Previous Tile* are commands on
every viewer, on F6 and Shift-F6, the keys desktops and browsers use to
move between the panes of a window (Ctrl-Tab is the browser's own). They
give the focus to the record a viewer names with `viewer-focus-record`: the
tile itself by default, so that its keys come to it, and the form at the
bottom for the listener, so that you can type at once. A function key
pressed inside an editor, one the editor does not take, goes on to its
tile, so F6 works from inside the listener too.

The menu key, or Shift-F10, opens the menu of the presentation or the tile
with the focus, by sending the world the right press that the mouse would.
For that, a presentation has to be able to have the focus, so the page
makes each one reachable with Tab, as a link is. Leaving a Lisp editor uses
the web's convention for an editor that keeps Tab for itself: Escape, and
then Tab. Stop is Ctrl-. as well as Cmd-., and a tile that takes every key
still leaves keys held with Meta or Control to the browser, so its
shortcuts keep working.

A screen reader needs to know what each part of the page is. The page now
says, with the roles and names of WAI-ARIA, the web's vocabulary for this:
a tile is a *region* named by its title, a menu a *menu* of *menu items*,
and a completion list a *list box* of *options*. What a listener form
prints, and its values, are *live regions*, which a screen reader reads out
as they appear. The world marks those blocks `:live`; the page turns the
mark into the attribute, as it turns every other property name into what
the browser needs.

We considered leaving all of this to the environment phase, with the window manager. We
built it now because phase 6 builds fields, which a person moves between
with Tab, and fields built before the focus rules would have been built
twice.

## What did it cost?

No Rust. In Lisp, the classes and the dispatch in `ui-viewers.lisp`,
`viewer-size`, `viewer-package` and `viewer-focus-record`, two commands in
`ui-commands.lisp`, and the scheme in `ui-themes.lisp`. In the page, the
`:events` a tile announces, the pointer's movement, the menu key, Escape and
Tab, and the roles. The tests in `crates/quokka-wasm` give a viewer methods
for a right press, the pointer's movement, a resize and a drop, and find the
platform's menu not opened, the size read, the drop its own and the tile
announcing the movement; another moves the focus between the listener and
the Tower of Hanoi with F6 and Shift-F6. A presentation in a drawing cannot
yet be reached with Tab, since only HTML elements take the focus there, and
the pointer's movement is sent only while the pointer is over the tile.
