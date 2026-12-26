# The display protocol and live text

Phase 4 (#134 tracks it). Its gate is to **edit and evaluate a form in the
browser**, and its scope in `docs/design.md` is a display protocol, a browser
renderer and one live-text viewer. This file records how they are built and
why; the book's Part XII tells the story as it happened. Everything here is
built for the phases after it too: phase 5 puts presentations and commands on
these records, and phase 6 puts the window manager, the browser and the
debugger viewer on these viewers. `docs/design.md`'s *Environment and UI* and
*Display: hybrid renderer* sections are the target this file serves; where a
decision here refines one of theirs, it says so.

> **Status (27 Nov 2026):** decided while planning phase 4, and built in
> steps B to I (#136–#143). Step H met the gate: a form is typed into the
> listener in a browser, evaluated, edited and run again. Step I added
> drawing. Where building changed a decision, the decision below says so.

## The pieces

A program draws by writing to a stream, as a Common Lisp program always has:
`(format t "~D cards" n)`, `(print x)`, and later `(present card 'card)` and
`(draw-circle* 60 60 40)`. What it writes becomes **output records**, Lisp
objects in a tree the world owns, one tree per viewer. The world sends the
page a description of those records, and of what changed in them, as
**messages**; a small **renderer** in the page turns messages into the DOM
and keeps nothing else. What the person does, typing or clicking, comes back
to the world as **events**. Messages and events are the display protocol.

```
 Lisp, in the world                          JavaScript, in the page
 ─────────────────────────────────────       ──────────────────────────
 a program        output records      messages        renderer       DOM
 (format, print,  ─────────────────►  ─────────►     ─────────►
  present, draw)  per viewer, with                   id → node
                  identities          ◄─────────
 viewers, the     ◄─────────────────   events        key, edit,
 command loop                                        click
```

Everything left of the arrows is Lisp (rule 1), so that a person can change
how anything looks or behaves from inside the world. The renderer knows a
closed set of record kinds and how to draw each; it never decides what to
draw, where a viewer goes, or what a key does.

## Decisions

### 1. Messages and events are S-expressions

A message is a list, printed by the world's own printer under
`with-standard-io-syntax` and read in the page by a reader of forty lines; an
event is a list printed by the page and read by the world's reader. Only
integers, double floats, strings, keywords and lists cross.

Two other shapes were considered. JSON is what a browser parses fastest, but
the world would need a JSON writer and reader of its own, and a person
reading the protocol in a debugger would read a second notation. Converting
heap objects to JavaScript objects in Rust would cost the world no steps to
encode, but it puts a walker over Lisp data below the primitive table, needs
the `js-sys` crate, and gives the native test host nothing to look at.
S-expressions are what SLIME and Swank have used between Emacs and a Lisp
since 2003 for the same reason: both ends already read and print them. A
message is a string, so the native host, the browser and a server pushing
over a WebSocket all carry it the same way, and a test compares strings.

### 2. Two host requests, and a host that may leave one waiting

`(%display message)` hands the host a message, and the host answers at once
with nothing. `(%await-event)` asks the host for the next event, and the host
answers when it has one, which may be much later. Both are host requests
(#35): the machine stops, the host answers between slices, and nothing on the
Rust side waits.

`%await-event` is the first request a host does not answer at once. Until
now a browser host answered every request it saw, and `host::pending` showed
it one at a time, the running process's first; a host that leaves the event
request waiting would then never see another process's `%display`. So the
host learns to list every waiting request and answer one by its place in the
list (`host::waiting`, `host::answer`). The machine is **idle** when every
process is parked on the host and the host has nothing to give: the page then
stops running slices until an event arrives, and an idle world costs no
processor time. A process that busy-waits in Lisp (`%wait-until`, as threads
and channels do today) keeps the machine from being idle; the environment is
built so that none does while it waits for the person.

### 3. Output records are Lisp objects with identities

A record is an instance of a class in `QUOKKA-UI`, with a number, its
**identity**, unique in the world and never reused, which the renderer uses
to find the node it made for it. The kinds the renderer knows are few and
grow by phase:

| Kind | Draws | Phase |
| --- | --- | --- |
| `:viewer` | a viewer's area, holding its contents | 4 |
| `:block` | children stacked downwards; text inside keeps its line breaks | 4 |
| `:text` | a run of text in one style | 4 |
| `:editor` | text the person edits, in place; a field's also `:single-line`, `:placeholder`, `:label` and, while it does not accept its text, `:invalid` | 4; fields 6 (step D, #302) |
| `:drawing` | shapes in a box of their own, as SVG (`:width`, `:height`, `:scale`) | 4 (step I) |
| `:group` | shapes under a transformation `(:transform (a b c d e f))` | 4 (step I) |
| `:shape` | one shape: `:type` `:rectangle`, `:ellipse`, `:line`, `:polyline`, `:polygon` or `:text`, its geometry, `:ink`, `:filled`, `:line-thickness` | 4 (step I) |
| `:tile` | a viewer's place in the layout: its frame, then the viewer | 5 (step E, #206) |
| `:frame` | a tile's title and command bar, drawn by Lisp | 5 (step E, #206) |
| `:button` | a command's button: `:label`, `:enabled`, and `:why` it does not apply | 5 (step E, #206); `:why` 6 (step D, #302) |
| `:menu` | the menu a right press opens, shown where the pointer was | 5 (step E, #206) |
| `:dialog` | a question over a tile, `:confirm`'s: its title, then the button that runs the command and Cancel; Escape presses the last | 6 (step E, #303) |
| `:presentation` | a record that shows an object, clickable; an SVG group inside a picture | 5 (step E, #205) |
| `:output` | a piece of `updating-output`, which the next drawing may put back unchanged; no box of its own (`display: contents`) | 6 (#299) |
| `:table`, `:row`, `:cell` | `formatting-table`'s rows of cells, drawn as an HTML table whose columns the browser sizes (`:x-spacing`, `:y-spacing`, `:equalize-column-widths`; a cell's `:align-x`, `:align-y`, `:min-width`, `:min-height`) | 6 (step C, #301) |

A message speaks of nodes as `(kind id properties child...)`, such as
`(:text 41 (:style (:fixed) :ink :dim) "CL-USER> ")`. A kind the renderer
does not know is drawn as its children, so an older page shows a newer
world's output plainly instead of failing.

Styles and inks are Lisp objects and names, never CSS (design, *Styles, not
CSS*): a text style is CLIM's family, face and size (`(:fixed :roman
:normal)`), an ink is a theme's name for a colour (`:accent`, `:dim`,
`:error`), and the renderer maps each to a class whose colours the theme
sets, light and dark.

**The theme is a Lisp object** (#150, phase 5 step F;
`lisp/library/ui-themes.lisp`): each ink's colour for a light page and a dark
one, and the looks of a few named roles (the listener's `:note`, `:strike` and
`:bar`, each an ink, a size, a face or a decoration). The world sends it as
data, `(:theme (:name n :inks ((ink light dark)...) :roles ((role .
plist)...)))`, before every `:reset`, and new inks as `(:theme-inks ((ink
light dark)...))`; the page writes them as CSS variables and classes, and a
record property the theme has a role for is drawn in that role's look.
A colour is `#rrggbb` on both sides (#237): `use-theme` and `define-ink`
check it with `%check-colour`, and the page drops an ink whose colours are
anything else. The page sets each variable with `style.setProperty` on its
root element, to the light or the dark colour as the scheme and the
person's system say, and its rules hold only names passed through
`className`, which leaves letters, digits, `-` and `_`. Until #237 the
colours were written into the style sheet as text, and an ink whose colour
was `red; } body { ... }` added a rule of its own, also from a `#form` link.
`define-ink` adds an ink, and `shade` makes one at a fraction of another's
strength, mixed with the page's colour (`:teal-25`), so a program can name a
colour of its own. Until #150 the inks were a closed set in the page's CSS.
Rejected: CSS as the theme language, which would have kept a program from
defining a colour.

### 4. Two ways a viewer's records change

A **recorded** viewer keeps what was written to it: the listener's transcript
grows at the end as forms run, and an earlier entry changes only when
something says so (a result struck through). Writing appends records and
queues the messages that append them; nothing is drawn twice. This is CLIM's
output recording, and it is what makes a long transcript cheap.

A **redisplayed** viewer draws itself again from its model, through the
generic function `display-viewer`, whenever the command loop says so (design,
*When a viewer redraws*). That is after every event but one kind: an `:edit`,
which the page sends for each character typed into an editor, redraws the
viewers only when the viewer it was for answers true from `viewer-input`,
meaning it used the text (a search field that filters as it is typed in).
The editor's record has the text either way. Redrawing every viewer for
every character cost a list of a hundred rows two seconds a keystroke
(#167). The new records are compared with the previous
drawing, child by child: a record of the same kind in the same place, or with
the same key when the program gave one, takes over the old record's identity,
and only what differs is sent. This is the reconciliation React made familiar
in 2013 for its "virtual DOM", done here over output records, which is what
`docs/design.md` asks for when it says redisplay compares records and not DOM
nodes. A record that keeps its identity and its place keeps its node, so an
editor in it keeps its cursor; one matched by key in another place is moved
by taking it away and adding it again, so its node is made anew (a `:move`
message could keep it, and is left until a viewer needs it).

**Records that say who they are are found wherever they moved** (#210,
phase 5's gate). A record with a key does, and so does a presentation with
none: it stands for its type and its object, compared with `eql`, as CLIM's
`updating-output` compares unique ids. The rest are matched in order with old
records of their own class, skipping the others, where matching first went
by place among all the children: a disk leaving the middle of the Tower of
Hanoi's drawing shifted every record after it onto one of another kind, and
the pegs were all taken away and sent again. Of the matched records, those
whose old places still rise from left to right stay where they are, and only
the others are moved: the *longest increasing subsequence* of the old
places, found by patience sorting, the rule Vue 3 uses to move a node's
children. After one move of the puzzle the page is told about one disk and
the one record that must move so that the drawing, which the page paints in
document order, stays in order.

**A piece whose inputs did not change is not drawn at all** (#299, phase 6).
Reconciliation sends only what differs, but the program still draws
everything, and a hundred rows drawn to find the one that changed cost a
key 4.8 M steps. `updating-output` is CLIM's macro of that name:
`(updating-output (stream :unique-id card :cache-value (phone card)) ...)`
makes an `updating-output-record` (kind `:output`, which the page draws as
a box-less `span`, `display: contents`, so a table row inside it stays the
table's). The next drawing looks for the record made under the same id at
the same level (inside the same `updating-output`, or at the top of the
viewer), from where the last one was found, and if the new cache value
passes `:cache-test` (`eql`) against the old, puts the old record itself
into the fresh tree without running the body. Reconciliation matches a
record with itself and leaves it alone; one put back into a different
parent is taken off the page and given again. The record keeps the fields
drawn inside it and the column its output ended in, which putting it back
restores. Without `:cache-value` the body always runs; outside a viewer's
drawing, and in a picture, `updating-output` only runs its body. With each
of a hundred rows in one, a key that moves a marker costs 0.58 M steps.

**The fresh record survives** (#157, decided 28 Nov 2026, built at the
start of phase 5 step E). When a fresh record matches an old one, the fresh
one stays in the tree and takes the old one's identity; the page knows
records only by number, so it sees the same record changed. With it go what
the page has of the old record: whether it is shown, its place among its
parent's children, how much of its text the page has (`%text-sent`, #166)
when the text is the same, an editor's caret, the entry in the table events
find records in (`find-record`), the focus, and any note already queued
about it. What differs is worked out against the old record before it is
dropped. So every slot of a record subclass is as last drawn (a
presentation's object and type, the function that drew it), and a record
`display-viewer` kept a pointer to is the record on the page. We rejected a
generic function `reconcile-record (old fresh)` that a subclass extends to
copy its slots into the old record: the smaller change, but it leaves every
subclass to remember its own slots, and a pointer to the fresh record
stale.

Phase 4's listener is recorded; the first redisplayed viewer is a test, and
phase 5's viewers are the first real ones. Both kinds go through the same
messages.

### 5. The browser edits text; the world keeps it

An `:editor` is drawn as a text area the browser edits itself, so typing,
selection, input methods, spelling and accessibility are the browser's, as
the design wants (*Graphics where needed*). Every change is sent to the world
as an event, and the world keeps the text in the record, so the world always
knows what is on the screen. The page's first report of an editor says the
whole text, `(:edit :target 17 :text "(+ 1 2" :start 6 :end 6 :number 1)`,
and each after it what changed since the last, `(:edit :target 17 :change (1 2
6 6 ")") :start 7 :end 7)` (#309, below). The record and the browser then agree, and redisplay sends nothing
for the change the browser already made.

Keys the world wants are announced in advance. A page cannot ask the world
whether a key is wanted and wait for the answer before the browser acts on
it, so each editor carries a **key table**, the keys bound to commands for it
(`"Enter"`, `"Meta+Enter"`), and the renderer stops the browser's own action
for exactly those and sends them as events: `(:key :target 17 :key "Enter"
:code "Enter" :modifiers (:meta))`. Every other key belongs to the browser.
This keeps the rule of the design's *Viewers, desktops and layout*, keys are
bindings to commands and the bindings are Lisp, without putting the browser's
text editing in Lisp. A Zmacs-style buffer in Lisp, every keystroke a message
both ways, was the alternative; it would make structural editing easy and
input methods and accessibility our problem. Phase 6's editor can revisit
this behind the same `:editor` kind.

Phase 4 draws an editor as a `<textarea>` that grows with its text, because
its caret and selection are reliable in every engine; `contenteditable`,
needed for coloured code, is a renderer change later.

Phase 5's help while you type (design, *Help while you type*; step H,
built 1 Dec 2026) adds four things to this decision and keeps it otherwise.

1. A key table entry may carry a condition on the caret, which the page
   checks itself: `("ArrowUp" :caret :first-line)` is taken only with
   nothing selected and the caret on the first line, so that elsewhere the
   arrow moves the caret (#200). A key held with Alt is named by its place
   on the keyboard (`"Alt+p"`, `"Alt+."`), since Option on a Mac turns the
   key into another character.
2. A Lisp editor (`make-lisp-editor`) announces its syntax, worked out from
   its readtable: `:syntax (:pairs "()" :quotes "\"" :escapes "\\" :bars
   "|" :comments ";" :block ("#|" "|#") :character "#\\" :terminators
   ...)`. `:pairs` gives each opening the closing the page matches it
   with: its conventional partner (`()`, `[]`, `{}`, `<>`) when that one
   closes, else the first closing, which for the reader also ends the list
   (#238). The page's scanner (`delimiters.js`) follows it to mark a
   delimiter with no partner and the pair at the caret, on a layer behind
   the text area, without a round trip for every move of the caret (#202).
   The text area's own text is transparent, and the layer draws it; the two
   share font, padding and wrapping.
3. The world changes an editor's text it did not just receive by a change
   to a range, `(:set id :edit (start end string expected))`, which the
   page applies on top of whatever was typed since, if the range still
   holds EXPECTED, and answers with an `:edit` event (`replace-editor-text`).
   A whole new text, as `:set :text` sends, wiped out typing the page took
   between the key and the answer.
   *Since 26 Dec 2026 the page reports a change the same way* (#309), so a
   key costs the same in a text of any length. What it changes is the text
   the page reported *last*, which the world keeps with the editor
   (`%editor-reported`), not the editor's text, which the world may have
   changed since. Reports are numbered; when one is missing or its range does
   not fit, the world changes nothing and asks for the whole text, `(:report
   id)`. The page sends the whole text unasked after a Stop, which throws
   away reports the world has not read, for an editor it was sent afresh, and
   always to a world that speaks a protocol older than 3. The other choice, a
   hash of the whole text with each report, would have read all of it on
   every key. A record that takes another's place in a redisplay takes its
   last report too. Changes the world has not read yet become one when they
   touch (`Change::followed_by` in the host), as whole texts replaced each
   other (#194), so typing ahead of a slow world queues one edit.
4. A record may be placed under a place in an editor's text,
   `:anchor (editor place)`: the list Tab opens (`:completions`, #201), and
   the menu that offers a name's definitions (#203).

### Known limits (review of #138–#143)

- A `:set :text` the world sends in answer to a key overwrote anything
  typed in the editor after the key, if the world was slow to answer.
  Step H changed a newline inserted by Enter, and a completion, into a
  change to a range (addition 3 above), which applies on top of later
  typing; the listener's history still replaces the whole text, since Up
  means the whole text should change.
- While a form reads through the nested loop, `%listener-evaluating` stays
  bound, so an error in another viewer's command would be taken for the
  form's. Nothing reaches this with one viewer.
- A nested read inside a nested read does not restore the outer one's
  state on returning normally; every way out of phase 4's debugger unwinds
  past both.
- An event's text is read with the standard readtable, so a qualified
  symbol in it (`cl::foo`) is interned. The page is the world's own host,
  so this is not a way in; a remote host would want a reader that refuses
  qualified symbols.
- A form after `#` in the page's address is run on load, as the dev
  console did; a link can run code in a fresh world, which cannot read
  files and keeps nothing.

### 6. The command loop is the main process, and owns the records

*Revised in phase 5 step D (#148, #149), 28 Nov 2026; what phase 4 built
follows the revision, for the record.*

**Records belong to the command loop.** Only the main process, which runs
the command loop, creates, changes or removes output records and flushes the
display. Any other process that wants something on the screen *posts* a
thunk: `(post-to-command-loop thunk)` queues it and wakes the command loop,
which runs it between events, followed by redisplay, as it runs a command;
`(call-in-command-loop thunk)` posts and waits for its values. A thunk
posted with `:redisplay nil` is followed only by a flush: it adds to records
already on the page and no viewer needs drawing again. The listener's
output and values are posted so, and the end of a form redraws, once
(#235); before, 2,000 printed lines drew a viewer beside the listener 97
times. Viewer code
holds no lock. This is the rule of CLIM's event queue and of most toolkits
(Swing's `invokeLater` and `invokeAndWait`). We rejected one lock around
every record operation and every flush, which every operation would pay
for, and under which a viewer could still see another process's half-made
change. The review measured what the old way lost: a thread queueing 3,000
notes while the main process flushed lost a few hundred of them between
`(reverse %display-queue)` and `(setq %display-queue nil)`.

Waking the command loop needs the machine, since it waits on the host for
`%await-event`: `%post-event` answers that request with the event
`(:posted)`, or, when the command loop is not waiting, marks it so that its
next `%await-event` answers `(:posted)` at once, and a post that falls
between its look at its queue and its wait is not lost (the permit of #147
again). The command loop runs everything posted before it waits.
Identities of records are taken with an atomic compare-and-swap, so a
process may build records detached, as a drawing is built, and post only
the attaching.

The functions a person calls to change the page take themselves to the
command loop (#234): `open-viewer` always; `close-viewer`, `set-layout`,
`redisplay`, `use-theme`, `define-ink` and `shade` unless there is no page
(a world at a terminal); and `(setf record-property)` and `focus-record`
for a record that is on the page. Anything else that would change a record
on the page, or on its way there, from another process (`add-record`,
`insert-record`, `remove-record`, `replace-record`, writing text, an
editor's text, a `flush-display` with something to send) signals an error
before it changes anything, naming `post-to-command-loop` and
`call-in-command-loop`, so the rule is enforced and not only written down. Until #234 half the exported functions obeyed
it and half changed records in the caller's thread, and nothing noticed:
a form adding 4,000 text records to a viewer on the page while keys were
pressed left 3,995 on the page.

**A listener form runs in a thread of its own** (#148). Enter starts one
for the entry. Its standard streams are a listener stream that keeps what
the thread writes and hands it to the command loop every `%lines-a-flush`
lines, or when the thread reads, shows values, flushes or ends; that reads
the lines entered in the entry, the thread parked until `%enter-line` wakes
it; and through which the debugger talks. Values, the new `*package*` and
the end of the run are posted. So the command loop always turns: other
viewers redraw while a form computes, and an error opens the debugger in
the form's thread, at its `0]` prompt in the entry, while the screen goes
on. The debugger's tile (#331, `docs/debugger.md`, *In the environment*)
reads that debugger's session and acts by entering lines at that prompt. A thread's `*standard-output*` is the host console unless it is given a
stream that posts, as the listener's form threads are.

**Events are objects** (#242, phase 6 step B3). Each message the page
sends is read into an instance of a class: `key-press` (a key the world
asked for by name), `key-down` and `key-up` (every key), `pointer-press`,
`pointer-release` and `pointer-move`, `click`, `edit`, `editor-point`,
`drop` and `resize`, under `keyboard-event`, `pointer-event` and `event`.
A viewer handles the ones it wants by methods on `viewer-input` specialised
on the event's class, CLIM's `handle-event`. The viewer is asked first for
every event; the platform acts only when the viewer's method answers false:
a button's action on a click, its menu on a right press, a presentation
dropped into an editor, help while you type in a Lisp editor, a command's
key. Two states of the platform take their events first: an open
completion list its keys and a press on a row, and a command waiting at
the command line for an argument a left press. What the page reports the
records keep before anyone is asked: an editor's text and caret on `edit`,
a tile's size on `resize` (`viewer-size` reads it).

The methods are also what the page is told. A tile says `:events`, the
classes among `key-down`, `key-up` and `pointer-move` its viewer has a
method for (a method on a class above them counts for each), worked out
with `compute-applicable-methods` and kept for each class until a method
of `viewer-input` is added or removed or a class changes. The page sends
such a tile every key going down and up, unless an editor in it has the
focus or Meta or Control is held, and the pointer's movement at most once
an animation frame. A raw key the viewer does not use runs a command bound
to it. While it draws, a viewer's `*package*` is `viewer-package`, by
default the package its class is named in, so a program's own names print
without a prefix; the inspector draws in the command loop's.

**Events the page sends** besides `:edit` and `:key`: `(:pointer :target id
:action :down|:up :x x :y y :button b)` for a press or release over a
record, in the drawing's own units inside a picture and in pixels from the
record's corner elsewhere; and `(:frame :seconds s)` at every animation
frame while a viewer whose display time is `:every-frame` is on the page,
which its record also says. A frame calls `viewer-tick` on each such viewer
and draws it again. Two frames the world has not taken become one, their
seconds added. A fraction is written as JavaScript writes it, `0.0167` or
`1e-7` (#229); an event the world cannot read, or of a kind it does not
know, is dropped with a line on the error console.

**The keyboard alone** (#241). *Next Tile* (F6) and *Previous Tile*
(Shift-F6) are commands on every viewer, and give the focus to
`viewer-focus-record` of the next tile's viewer: the tile, or the
listener's form. From inside an editor a function key the editor does not
take goes on to its tile, so F6 works there too. The menu key, or Shift-F10,
opens the menu of the presentation or tile with the focus; presentations
can be reached with Tab. In a Lisp editor, where Tab is completion, Escape
and then Tab leaves it. Enter and Space on a button are the browser's
everywhere. Stop is Cmd-. or Ctrl-.. Tiles are regions named by their title,
menus menus of items, completion lists list boxes, and blocks with `:live`
(what a listener form prints, and its values) live regions.

**Tiles, buttons and menus** (#206, phase 5 step E). Every viewer is shown in
a tile, a record holding the tile's frame and then the viewer's own record.
The frame is drawn by Lisp, by the generic function `display-viewer-frame`,
whose default draws the title and a button for each command in the viewer's
command bar (the window's own *Zoom*, *Split* and *Close* last); the page
stopped making title bars, as #150 decided. A frame is redrawn after an
event only when `viewer-frame-cache-value` (the title, and each bar
command's label and whether it applies) has changed, CLIM's cache value,
since making half a dozen records for every tile after every key was a
third of what a key cost. A button is a record with an action in a slot of
its own; the page draws a `<button>`, disabled when the command does not
apply, and sends `(:click :target id)`. A tile announces its commands' keys
as `:keys`, as an editor announces its own, and while it has the focus and
no editor in it does, the page sends a key in that list as `(:key :target
tile ...)`; the world gives it to `viewer-input` first and to the commands
if that answers false. A right press, `(:pointer ... :button 2)`, over a
presentation opens a menu of the commands that apply to its type, and
elsewhere in a tile a menu of the viewer's commands; it is a `:menu` record
in the tile, which the page shows where the pointer went down, and any
other press, click or key closes it. The page reports each tile's size,
`(:resize :target id :width w :height h)`, which redraws nothing and tells
`open-viewer` which side of a tile is longer.

#### As phase 4 built it


The environment's top level is a **command loop** running in the main
process: wait for an event, give it to the viewer it is for, run what it asks,
send what changed, and wait again. In phase 4, evaluating a form in the
listener happened in that loop, inside the command that handles Enter. A form
that read, such as `(read-line)` or the debugger's prompt after an error, read
from the listener's stream, and that stream's reader ran a **nested** command
loop until the person entered a line: editing, and other viewers, went on
working while the form waited. Since step D each form runs in a thread of its
own and its read parks (`%await-line`); the nested loop, `read-event-loop`,
is left only for a read the command loop's own process makes. This is how Genera's listener and CLIM's input editor
read, and how a modal dialog in a desktop toolkit runs its own event loop.

We considered the listener evaluating in a process of its own, Genera's
arrangement for some activities, with the command loop handing it forms over
a channel. Two processes would have had to share the listener's records, and
a process waiting on a channel then busy-waited, which kept the machine from
ever being idle (decision 2). One process, with nested loops, had neither
problem. Parking (#147) removed the second reason and posting to the command
loop the first, which is the revision above. A program that wants to run beside the listener still starts a
process of its own (`docs/processes.md`), and redisplays from it.

#### Stopping a form, and errors

A form that never ends is stopped from the page: its Stop button, or
Cmd-period, asks the host to end the computation. The host's next slices
wind it down, running its cleanups with only the main process running
(#173, #249, `docs/processes.md`), then abandon what is left
(`vm::recover`) and start the command loop again, which redraws from the
records, so nothing on the screen is lost; the program is sent the event
`(:interrupted)`. Input the
world has not yet read (keys, edits, presses, clicks and drops, not sizes,
frames or uploads) is thrown away, as a terminal flushes its input queue on
an interrupt, so that an Enter typed before Stop cannot start its form after
it (#298). A program
that fails three times running before it once waits for the person is not
started again (review of #137). *Provisional:* an interrupt that enters the
debugger in the running form, through the interrupt frame
`docs/processes.md` designs, is better and is not built.

Errors find their way as follows (#141). The listener runs each form under a
handler that calls the debugger when it is on, and the environment turns it
on, since the listener is a console that can answer it: the debugger's
banner, restarts and backtrace are written into the form's entry, and its
`0]` prompt reads from an editor there, the form's thread parked until the
person enters a line, as any read of a listener form is. The
command loop's own handler catches what a viewer's methods signal outside a
form, writes the message into the focused viewer and returns to the loop;
it leaves alone an error inside a form the listener runs
(`%listener-evaluating`), which is the listener's.

### 7. Every record remembers the code that drew it

The menu a right press opens offers *Show the code that drew this* on
anything a program drew (design, *Point at anything*; built in #243): the
definition of the function the record, or the nearest record around it,
keeps, shown in the inspector (`%show-code-buttons`, `%drawing-definition`).
When a record is made, `%drawing-function` asks the machine for the
innermost frame whose function is not part of the output machinery, one
frame at a time through the primitive `%frame-callee`, which walks the
frame chain and allocates nothing; it looks at most 64 frames out, and the
record keeps that function. A function counts as machinery when its name is
in `COMMON-LISP`, `KEYWORD`, or one of Quokka's system packages (`QUOKKA`,
`QUOKKA-GRAY`, `QUOKKA-UI`, `QUOKKA-MOP`, `QUOKKA-DEBUG`, `QUOKKA-THREAD`);
a local or anonymous function never counts, since the function around it is
the definition to show. A method counts when its generic function does,
and also when it is a method on a system generic function specialised on a
program's class: a viewer's `display-viewer` method is the program's code
(#243; until then a method counted by its generic function's name alone,
and every record Hanoi's puzzle drew named nothing). So the prompt's record names the environment's own `listener-prompt`
(`QUOKKA-ENV`), and a line `dump-db` printed names `dump-db`. One
consequence, noted in review: a program's own method on a Gray stream
generic function, such as `stream-write-char`, is named in `QUOKKA-GRAY` and
counts as machinery, so the record names the function that wrote to that
stream; we think that is the right answer, and #243 kept it as an exception
to the rule for methods.

### 8. Layout is part of the protocol

The message `(:layout tree)` says where each viewer is: a tree of splits
with a direction and weighted children, as decided for the window manager
(design, *Viewers, desktops and layout*), with tiles at the leaves. The
renderer lays the tree out with CSS flexible boxes and decides nothing about
it. Phase 4 sent a tree of one viewer, the listener; since phase 5 step E,
`open-viewer` splits the tile with the focus along its longer side (#207),
and one tile can be zoomed to fill the surface while the tree under it stays
as it was. A tile the page already has is sent as its number alone, `(:tile
id nil)`, so its contents stay; one it does not have is sent whole. Since
phase 7 step C (#326) the tree is the shown desktop's, with a strip of the
desktops docked above it as the command line is docked under it: both are
ordinary viewers at weight 0, so the protocol did not change. Since #337 the
page draws a handle in the gap between two parts of a split that share its
space (neither of weight 0). Dragging it moves the boundary in the page
alone; letting go sends `(:split-sizes :tiles (id...) :sizes (n...))`, the
first tile of each part and each part's size in pixels, and the world makes
the sizes the split's weights, so that the next `:layout` carries them. A
split has no number of its own, and its parts' first tiles name it; an event
naming a split the layout no longer has is answered with the `:layout` the
world has.

### 9. Streams are Gray streams

A viewer's stream must be a stream to `format`, `print` and `read-line`, and
a Lisp class to the toolkit. Common Lisp's standard has no way to define a
stream class; the Gray streams proposal (David Gray, 1989), which every
current implementation provides (SBCL's `SB-GRAY`), does, with classes such as
`fundamental-character-output-stream` and generic functions such as
`stream-write-char` and `stream-read-char`. Quokka's library streams are
structures with fixed kinds; they gain a third kind, any instance of
`fundamental-stream`, dispatched to the generic functions, while string and
console streams keep their fast paths. The names are SBCL's, in
`QUOKKA-GRAY`, so a differential file defining a stream class runs on both.

### 10. Weak references wait

`docs/design.md` planned weak pointers and weak-key tables for phase 4, "with
the output records that first need them". Planning found nothing in phase 4
that needs them: records are reached from their viewers, and redrawing after
a definition changes (*When a viewer redraws*) walks the visible viewers'
records rather than an index from functions to records. They are built when
something does need them, the first likely candidate being phase 5's table
from objects to the presentations that show them.

### 11. Three packages

`QUOKKA-UI` is the platform, the package the tutorials use (`(:use
:common-lisp :quokka-ui)`): records, styles, viewers, redisplay, the command
loop, later drawing, presentations and commands. `QUOKKA-ENV` is the
environment built on it: the listener now, the inspector and browser later;
mock-up 03 finds `listener-prompt` there. `QUOKKA-GRAY` holds the Gray
streams. All three are Quokka's extensions, in packages of their own (rule 6).

### 12. Testing in three places

The world's half is tested from Rust with a scripted host, which plays events
into a world and collects the messages it sends (`crates/quokka-wasm`'s
`Quokka`, the same object the page drives). The messages are compared as
text, the snapshots the design's testing table asks for. The renderer is
split into a **model**, which applies messages to a tree of plain objects and
can print it as text, and a **view**, which keeps the DOM in step with the
model. The model runs in Node against a real world (`scripts/smoke-wasm.mjs`),
which is the design's text-dump renderer; the view runs in headless Chrome
(`scripts/smoke-browser.sh`), which is the gate's test.

### 13. The page is the environment

`www/index.html` becomes the environment: it loads the world, starts the
command loop, and runs slices while the world is busy. The dev console moves
to `www/console.html`, unchanged, because a page that evaluates a line with
no renderer is still the quickest check that the browser build works.

## Message reference

Messages go from the world to the page; each `%display` carries a list of
them, applied in order.

| Message | Meaning |
| --- | --- |
| `(:reset layout :protocol n)` | forget everything and show LAYOUT, whose tiles carry their contents; N is the protocol the world speaks, 2 since tiles (#206) and 3 since an edit may say what changed (#309), and a page that knows an older one says so |
| `(:layout layout)` | arrange the tiles again; the contents of those the page has stay |
| `(:append parent node)` | add NODE at the end of PARENT's children |
| `(:insert parent before node)` | add NODE in front of PARENT's child BEFORE |
| `(:replace id node)` | put NODE where record ID is |
| `(:remove id)` | take record ID away |
| `(:set id property value...)` | change properties; nil removes one |
| `(:set id :edit (start end string expected))` | replace characters START to END of editor ID's text with STRING, if they are still EXPECTED; the page answers with an `:edit` |
| `(:append-text id string)` | add STRING to the end of text record ID's text |
| `(:report id)` | a report of editor ID's text was lost: send the whole text (#309) |
| `(:focus id)` | put the caret in editor ID, or give tile ID the focus |
| `(:theme (:name n :inks (...) :roles (...)))` | the theme: every ink's colours, light and dark, and each role's look |
| `(:theme-inks ((ink light dark)...))` | inks added to the theme, or given new colours |
| `(:upload)` | ask the person to choose a file, and send its text back as an `:upload` event (#306) |
| `(:download name text)` | save TEXT on the person's computer as a file called NAME (#306) |
| `(:download-files archive (name text)...)` | save the files on the person's computer as one zip archive called ARCHIVE: an exported system (#329) |
| `(:export-page file system open (name text)...)` | make a web page called FILE of SYSTEM, whose exported files follow, with the environment in it if OPEN, and save it on the person's computer; the page answers with `:page-exported` (#329) |
| `(:application-stopped message report)` | an exported application had an error nobody handled: show MESSAGE in its place, and offer to restart it or to save REPORT (#329) |
| `(:kept what count)` | what an exported application has to say about the data its page keeps (#344): WHAT is `:nothing`, the page said it can keep nothing and the application has data to keep; `:not-all`, something entered is not kept; `:unread`, COUNT objects kept by another version cannot be read by this one; or `:interrupted`, they were not read to the end, and the page stops the application |
| `(:save-point name)` | keep the world as it is now, data and all, as a save point called NAME; the page answers with `:save-points` (#328) |
| `(:restore-save-point id)` | make save point ID the world and open it again: the page replaces the world, which ends (#328) |
| `(:forget-save-point id)` | remove save point ID; the page answers with `:save-points` (#328) |
| `(:uncommitted n)` | N of the world's definitions differ from their system's last commit, for the start page to say; sent when the number changes (#328) |

A place in an editor's text, `:start` and `:end` in both directions, is
counted in characters, as the world counts a string. The browser counts in
UTF-16 units, two for a character outside the Basic Multilingual Plane, and
the page converts (#193).

Where a new record goes is said by the sibling it goes in front of, worked
out when the world flushes its queue of changes, from the tree as it is
then: a place given as a number would be thrown out by a record added and
taken away again before the flush.

The properties are names, never CSS: `:style` (a text style), `:ink`, `:text`
(of a text or an editor), `:start` and `:end` (an editor's selection),
`:keys` (an editor's key table, or the keys a tile's commands want),
`:title` (the text that is a frame's or a menu's title), `:label` and
`:enabled` (a button's), `:events` and `:every-frame` (a tile's), `:live`
(a block read out as it changes),
`:readonly` (an editor that keeps what was typed), `:syntax` (a Lisp
editor's, for marking delimiters), `:margin ((start label) ...)` (labels
beside a Lisp editor's text, each level with the line its stretch starts
on, which the page moves with the text as it is typed and marks where a
stretch changed, #334), `:anchor (editor place)` (a list or menu
placed under a place in an editor's text), `:selected` (the chosen row of a
completion list), `:layout :row` (a block
whose children stand side by side), and three the listener uses, `:strike`
(struck through), `:note` (a small note) and `:bar` (output set apart by a
bar).

A layout is `(:split direction (weight layout)...)`, with direction
`:horizontal` (side by side) or `:vertical` (one above the other), or a
tile node `(:tile id properties frame viewer)`.

The page reads and applies the batches of one `take_messages` one at a
time, so a batch it cannot read loses only itself and what follows it; it
then sends `(:resend)` (#240).

Events go from the page to the world, one per `%await-event`.

| Event | Meaning |
| --- | --- |
| `(:edit :target id :text string :start n :end n :number k)` | editor ID now holds STRING, selected from START to END; K counts the page's reports of this editor |
| `(:edit :target id :change (j k from to string) :start n :end n)` | report K of editor ID: the text of report J with STRING in place of its characters FROM to TO (#309); J is K − 1, or less when the host made one change of several that waited |
| `(:key :target id :key name :code code :modifiers (...) :start n :end n)` | a key in ID's key table was pressed, with the caret where it was; or a key tile ID's commands want |
| `(:key-down ...)`, `(:key-up ...)` | every key, for a tile whose `:events` name them |
| `(:pointer :target id :action :down\|:up :x x :y y :button b :modifiers (...))` | a press or release over record ID |
| `(:pointer-move :target id :x x :y y :button b :modifiers (...))` | the pointer moved over record ID, for a tile whose `:events` name it |
| `(:drop :target id :source id :start n)` | presentation record SOURCE was dragged onto ID, at place N of an editor's text |
| `(:click :target id)` | button ID was pressed |
| `(:point :target id :start n :end n)` | a Cmd-click (Ctrl-click off a Mac) in Lisp editor ID, which put the caret at N: open the name there |
| `(:resize :target id :width w :height h)` | tile ID is now this big |
| `(:split-sizes :tiles (id...) :sizes (n...))` | the gap between two tiles of the split whose parts begin with tiles ID was dragged, and its parts are now N pixels long: the world keeps the sizes as the split's weights (#337) |
| `(:frame :seconds s)` | an animation frame, while an `:every-frame` viewer is on the page |
| `(:upload :name n :text t)` | the file the person chose after an `(:upload)`: its name, without its folder, and its text, which the world puts on the image host (#306) |
| `(:save-points :kept k :points ((id name ms)...))` | the world's save points, newest first, each with the milliseconds since 1970 it was made at; K is nil for a world kept nowhere, which can make none. Sent when the world starts and after each change (#328) |
| `(:page-exported :file f :problem p)` | the web page F of an `(:export-page)` is saved, or P, a string, says why it could not be made (#329) |
| `(:interrupted)` | the page abandoned a computation and restarted the loop |
| `(:resend)` | the page could not read what the world sent: send the theme and a `:reset` of the surface, restarting no viewer (#240) |

`:key` is the character or name the key produces (the browser's `key`), and
`:code` the key's place on the keyboard (the browser's `code`), which the
design's games use (*Keys*); modifiers are `:shift`, `:control`, `:alt` and
`:meta`.

## The steps

The tracking issue's Order table is the authoritative list; each step has an
issue.

| | Step | Needs | Issue |
| --- | --- | --- | --- |
| A | this design | — | #135 |
| B | Gray streams | — | #136 |
| C | the host requests, waiting requests answered by place, idle | — | #137 |
| D | output records, styles, the recording stream, messages | B, C | #138 |
| E | viewers, redisplay by reconciliation, the command loop, nested reading | D | #139 |
| F | the renderer: model and view, layout, editors, key tables | C | #140 |
| G | the listener: entries, prompt, values, re-running an edited form, the debugger at the listener | E, F | #141 |
| H | the gate: edit and evaluate a form in the browser, tested headless | G | #142 |
| I | drawing records, `with-drawing`, SVG | E, F | #143 |
