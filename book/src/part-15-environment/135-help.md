# Help

> *Where this fits.* Chapter 112 made every action in the environment a
> *command*, an ordinary function with a description beside it, reached by
> a button, a key, a menu or its name typed on the command line under the
> tiles. Since then the commands have grown to twenty-eight, the keys to
> about as many, and the environment had nowhere that said what they are.
> This chapter adds a help viewer that lists every command and every key,
> made from the commands themselves, so that a command anyone defines is
> listed as soon as it exists.

*Status: done, step C2 of phase 7 (#335).*

## What can I type here?

The command line has been there since phase 5, and it has always been the
quickest way to do anything: type *Next Desktop*, or enough of it, and press
Enter. But to type a command's name you have to know it, and nothing on the
screen told you. Some commands have buttons, some have keys, some appear
only in the menu of something you press on, such as *Edit Package As Text*
on a package, and the rest could be found only in the manual or the source.
The request that started this step, after the first days of using the
environment for real work, was for exactly that: a list of the commands that
can be typed into the bar at the bottom, and a table of the keys.

Press **F1**, or the *Help* button at the end of the command line, or type
*help* on it, and a tile opens beside your work with three parts. The
commands come first, grouped by what they apply to: those on every tile,
then those in one kind of viewer (*In a listener*, *In an inspector*), then
those on something you click (*On a package you click*). Each has its name
as you type it, its keys under the name, and a sentence saying what it
does; one that needs more than the tile, such as *Download File*, says what
it will ask for: *Then click a string.* The keys come next, in three
tables: the keys of commands, the keys an editor handles while you type,
and the few the page handles anywhere, such as Cmd-. for Stop.

## A list made from the commands

The help could have been a page of text, written once, like the manual's
section on keys. It would have been simple, and wrong within a week: every
step of this phase adds commands, and a written list is only as true as
the last time someone remembered to update it. And it would never list a
command you defined yourself.

So the help reads the table of commands. Every `define-command` puts a
command object into `%commands`, holding its name, what it applies to, its
keys and its documentation, and the help walks that list. This is what the
Lisp machines did. On a Symbolics machine running Genera, the Help key
listed the commands of the *command table* in force, the table of commands
the program you were in understood, and Emacs's `C-h b` (*describe-bindings*)
still lists every key bound where you are. Both answer from the same tables
the system uses to run the commands, so the answer cannot drift from what
the keys and names do.

The commands are grouped by the type each applies to, and the heading is
made from the type's name:

```lisp
(defun %command-group-heading (command)
  (let ((type (command-applies-to command)))
    (cond ((eq type 'viewer) "On every tile")
          ((%viewer-command-p command) (format nil "In ~A" (%thing-text type)))
          ((or (eq type t) (null type)) "On anything you click")
          (t (format nil "On ~A you click" (%thing-text type))))))
```

`%thing-text` was already half there. When a command typed on the command
line needs something clicked, the command line asks for it by its type, as
in *Greet: click a person*. It used to write "a" in front of every type,
and the help's first draft showed *In a inspector*. Both now share one
function, which writes "an" before a vowel. It does not know that "an hour"
takes "an" too; no presentation type in the system begins with a silent
letter yet.

## Where a command's sentence comes from

The first version of the help listed every command with an empty third
column. Each command's function has a documentation string, the string at
the start of a function's body that says what it does, which Common Lisp
keeps and gives back through `documentation`:

```lisp
(define-command (help :applies-to viewer :label "Help" :keys (:f1)) (v)
  "List every command and every key."
  (declare (ignore v))
  (%in-command-loop #'%show-help)
  (values))
```

`define-command` writes a `defun` for the function, with that string in it,
and asking `documentation` for the function answered nil. The reason is in
how Quokka keeps a function's string (chapter 84 and #259): it is the
string in the *defining form the world recorded*, provided that form made
the function there now. The form recorded for a command is the whole
`define-command`, a definition of its own kind. The `defun` inside it is
part of that, not a definition of a function the world knows by itself, so
there was no function definition with a string in it to find.

Commands already had a `:documentation` option, which no command used. We
could have written every docstring a second time as that option, or taught
`documentation` to look inside a command's definition. We chose a third
way: `define-command` takes the body's string as the command's
documentation when no `:documentation` is given, found by the function
that finds a `defun`'s:

```lisp
:documentation ,(or (getf options :documentation)
                    (%body-documentation body))
```

`%body-documentation` follows Common Lisp's rules for where the string may
be (CLHS 3.4.11): among the declarations at the start of the body, before
or after them, and never the last form, since a string that is the whole
body is the value the function returns, not its documentation. Our first
version looked only at the first form, and the review found that it missed
a string written after a `declare`. With that, every command in the system had its sentence,
because each had been given one when it was written.

## Keys that belong to no command

Some keys belong to no command. Enter at the listener's prompt runs the
form, Tab indents or completes, Alt-. opens the definition of the name at
the caret: these are an editor's keys, handled by the editor record as you
type, and the page decides what to do with them before the world has a
chance to look (chapter 97). Stop, Shift-F10 and Tab between presentations
are the page's own. None of these is in `%commands`, so the help cannot
derive them, and they are written out by hand as two tables:

```lisp
(defvar %typing-key-help
  '(("Enter" ("Enter")
     "At the listener's prompt, run the form; in a form not finished, a new line, indented.")
    ("Shift-Enter" ("Shift+Enter")
     "A new line, not indented.")
    ...
    ("Alt-." ("Alt+.")
     "Open the definition of the name at the caret.")
    ...))
```

Each row has the keys as the help writes them, the same keys in the page's
own names (`"Alt+."`), and what they do. The middle part is for a test.
Every editor announces to the page which keys it wants from the browser, a
*key table* (chapter 97): `%listener-keys`, `%history-keys`,
`%lisp-editor-keys`, `%definition-editor-keys` and the command line's. The
test `the_help_names_every_key_an_editor_asks_for` collects every key in
those tables and fails if one is missing from the help's. A written table
is kept true by a test where it can be, and we checked that this one bites
by renaming `"Alt+."` in the help: the test failed with `(:MISSING
"Alt+.")`.

The page's names are not the names a person reads. The page calls a key
`Shift+F8` or `Meta+Enter`, which are the browser's names for it, while the
manual writes Shift-F8 and Cmd-Enter, as macOS and most documentation do.
The help converts them with a short table of replacements (`Meta+` becomes
`Cmd-`, `Arrow` disappears, so `ArrowUp` is Up), so that the names in the
help are the names in the manual and the book.

## One help, wherever you ask for it

The help is a viewer, `help-viewer`, opened like any other. Asking a
second time does not open a second one: if a help viewer is shown, F1
gives it the focus. "Shown" is meant exactly. Each desktop (chapter 134)
gets a help of its own, and a help in a tile that a zoom hides is not
found, so F1 opens a second one beside the zoomed tile, which ends the
zoom. We left it so, since giving the hidden one the focus would mean
undoing a zoom you asked for. On a desktop whose layout has a `:tools`
slot, help opens there, as the inspector does (chapter 134), through the
same generic function:

```lisp
(defmethod viewer-preferred-slot ((viewer help-viewer)) :tools)
```

## Drawing it once

Every visible viewer is drawn again after every event, every key typed
anywhere (chapter 96). The help lists twenty-eight commands in thirteen
tables, a few thousand steps to draw, and it changes only when a
command is defined. So the whole help is one `updating-output` (chapter
130), whose cache value is `%commands-epoch`:

```lisp
(defmethod display-viewer ((viewer help-viewer) stream)
  (updating-output (stream :unique-id :help :cache-value %commands-epoch :cache-test #'eq)
    (%draw-command-help stream)
    (%draw-key-help stream)))
```

`%commands-epoch` is a fresh cons, made whenever a command is defined, so
`eq` on it is true until the commands change. A help viewer left open costs
the frame around it after each event, and is drawn again whole once each
time someone defines a command. The test
`help_lists_every_command_and_every_key` defines a command at the listener
and finds it in the help at once, with its sentence and its key.

## Making the columns line up

The help is drawn with `formatting-table`, CLIM's table (chapter 123),
which the page turns into an HTML table whose columns the browser sizes to
their contents. The first version had a table for each group of commands,
and the names column of each was as wide as that group's longest name, so
the descriptions started at a different place in every group.

We tried one table for every group, with each heading as a row of it. The
columns lined up, but the heading was now a cell in the names column, and
the browser, which gives the widest column most of the space and shrinks
the others to their longest word, wrapped *Close Desktop* onto two lines.

What worked was CLIM's own option for this, `:min-width` on a cell. Every
table in the help gives its first column the same least width,
`%help-names-width`, 190 logical pixels with the space after it, which the
system's longest command name, *Edit Inspected Definition*, fits in; the
keys go under the name, one to a line, rather than in a column of their
own, which on a half-screen tile left too little room for the sentences. A
person's command with a longer name still wraps, and pushes that one
group's sentences to the right.

## What did it cost?

No Rust and nothing in the page. `help.lisp` is new; `define-command`
takes the body's string; the command line has a *Help* button; and
`%thing-text` is shared.

The help command applies to every tile, and every frame looks through every
command of its viewer for the ones in its bar. One more command made
drawing a frame 36 steps dearer, 4,744 steps instead of 4,708, about 0.8%,
and a hundred rows with a button each 0.07%. Choosing `QUOKKA-UI` in the
browser costs 0.4% more, for the definitions the help added there. Two
tests that write out a tile's keys in full now include F1, and the
command line on the smoke test's screen ends with `{Help}`.

## What is still missing?

The help cannot answer "what does this key do?". Emacs's `C-h k` waits for
a key and describes the command bound to it; here you look the key up in
the table. It cannot be searched either, beyond the
browser's own Cmd-F.

A command's sentence says what it does, not what each argument is. A
command that asks for something to be clicked says what, *Then click a
string*, but not why. And a viewer that takes keys raw, as a game does
(chapter 122), handles them in its own `handle-event` method, which no
table names, so the help cannot list them; a program that wants its keys in
the help gives them to commands.
