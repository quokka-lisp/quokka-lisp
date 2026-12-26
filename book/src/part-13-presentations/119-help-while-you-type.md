# Help while you type

> *Where this fits.* Phase 4 made the listener live text: every form you
> type stays an editor, and Enter runs it (chapters 98 and 99). Phase 5 gave the
> environment presentations and an inspector (chapter 112), and kept every
> definition's source, the system's own included (chapters 84 and 118). This
> chapter uses all of that to help while you type: Up brings back a form
> you entered before, Tab indents a line and completes a name, a
> parenthesis with no partner is drawn in red, and a click on a name opens
> its definition. They are the
> things a beginner following a book misses first. The chapter is also about
> a boundary that runs through every interactive system: what the screen
> must decide by itself, at once, and what it may ask the program about.

*Status: done, step H of phase 5, issues #200 to #203; indentation came
on 4 Dec 2026, #322.*

## What the page decides, and what it asks

The page and the world talk in messages (chapter 94). A key goes to the
world as an event, the world thinks, and its answer comes back with the next
batch of messages. At the speeds chapter 114 measured, a round trip takes
around 15 milliseconds in the browser. That is quick enough to complete a
name when you press Tab, since you expect to wait a moment for a list. It
is far too slow for anything that has to follow the caret: an arrow key
repeats thirty times a second, and a highlight that trails the caret by a
round trip looks broken.

Chapter 97 already met this problem with keys. The page cannot ask the
world whether Enter should run the form or make a new line, because by the
time the answer arrived the browser would have acted. So each editor
carries a *key table*, the keys the world wants, announced in advance, and
the page stops the browser only for those. The world keeps the rules; the
page applies them without asking.

The kinds of help divide the same way. Completion, indentation and opening
a name ask the world, once a keypress, because only the world knows which
symbols exist, what they name, and where they were defined. History and the
delimiter marks need an answer before the next keystroke, so the world
tells the page the rules in advance, and the page applies them itself.

## History, and a key with a condition

At the listener, Up should bring back the form entered before, as in a
shell. But a form can have several lines, and on those Up must move the
caret, as it does in any text. Chrome's console and Jupyter take Up for the
history only when the caret is on the first line. We did the same, which
needed one change to key tables: an entry may now carry a condition on the
caret.

```lisp
(defvar %history-keys
  '(("ArrowUp" :caret :first-line) ("ArrowDown" :caret :last-line) "Alt+p" "Alt+n"))
```

The page checks the condition itself, with nothing selected and no newline
before the caret:

```js
if (where === "first-line" && area.value.lastIndexOf("\n", area.selectionStart - 1) >= 0) return false;
```

The world still decides which keys mean what and when; the page only looks
at the caret. Only the entry at the bottom of the listener has these keys.
When a form runs and a new entry appears below it, the old entry's key table
loses them, so Up in an earlier form moves the caret again.

SLIME, the Emacs environment for Common Lisp, recalls with Meta-p and
Meta-n wherever the caret is, and we wanted those too. The browser's Meta
key is Cmd on a Mac, and Chrome never lets a page have Cmd-N, so we used
Alt. Then Option-p on a Mac turned out to arrive as the character `π`. A
key held with Alt is therefore named by its place on the keyboard, which
the browser reports separately as `KeyP`, and the world's key table says
`"Alt+p"` whatever the layout makes of it.

The history is the forms of the transcript's entries, newest first. A form
that failed is kept too, since that is often the one you want to fix. What
you had typed when you first pressed Up is kept and comes back after the
newest form, as readline keeps it.

## Completion

Tab with the caret at the end of a name, on a line already indented right
(see *Indentation* below), asks the world for the names that could
complete it. The world first has to find the name, and the text
around it is Lisp, not words: `"car"` is a string, `; car` a comment and
`#\c` a character, and none of them holds a name. So `%editor-tokens`
walks the text up to the caret, asking of each character what the current
readtable makes of it, skipping strings, comments and characters as the
reader does, and collects the *tokens*, the runs of characters the reader
would turn into a symbol or a number (chapter 38). At first it asked the
readtable about every character of the whole text, at 230 steps a
character; chapter 114 tells how it came down to about 65.

Finding the symbol a token names needs care too. The obvious way is to call
`read-from-string`, but reading a name *interns* it: it makes the symbol
if it does not exist, and leaves it in the package for good. A listener in
which every half-typed name stayed behind as a symbol would be a strange
place. So the world collects the token with the reader's token loop, which
handles escapes, bars and the readtable's case exactly as `read` would, and
then looks the name up with `find-symbol`, which never makes anything.

A name matches by its beginning, and also by its hyphenated parts:
`m-v-b` finds `multiple-value-bind`, and `w-o-t-s` finds
`with-output-to-string`. Zmacs, the editor of the MIT Lisp Machines,
completed this way, and SLIME's `slime-complete-symbol*` does today. The
test walks both strings once, jumping past the next hyphen in the name
whenever the pattern has one:

```lisp
(defun %compound-from (pattern i pn name j nn)
  (cond ((>= i pn) t)
        ((eq (char pattern i) #\-)
         (let ((hyphen (%hyphen-from name j nn)))
           (and hyphen (%compound-from pattern (+ i 1) pn name (+ hyphen 1) nn))))
        ((and (< j nn) (eq (char pattern i) (char name j)))
         (%compound-from pattern (+ i 1) pn name (+ j 1) nn))
        (t nil)))
```

A plain beginning is the case of a pattern with one part, so one test
serves both.

With one candidate, it is inserted. With several that share a longer
beginning, the beginning is inserted, as readline does. Otherwise a list
opens under the name, showing each candidate's kind and, for the chosen
one, its lambda list: `(mapc function list &rest more)`. The lambda list
comes from the definition's form, which the system's own definitions keep
as text since chapter 118. While the list is open, the editor's key table
is the list's: Up and Down choose, Enter or Tab take one, Escape closes,
and typing on narrows the list.

Right after an open parenthesis, functions and macros come first in the
list; elsewhere variables do. Nothing is left out because of where the
caret is. Common Lisp is a *Lisp-2*, in which one symbol can name a
function and a variable at once (`list` is a function, a class and a common
variable name), so a position only says which is likelier.

To show a candidate's kind, the world asks what the symbol names: a class,
a variable, a special operator, a macro, a function. The first version
asked `fdefinition` of any symbol that `fboundp` admitted, and the review
after phase 5 found a name for which the two disagreed. `%handler-case` is
the compiler's own special operator, the one `handler-case` expands into
(chapter 20). The machine counts a symbol with a special operator's code as
defined, so `fboundp` was true of it, but `special-operator-p` knew only
the standard's 25 names, so `fdefinition` looked for a function and
signalled. Typing `(quokka::%handler-c` and Tab showed no list and printed
an undefined-function error under the listener, which is the one thing
help while you type must never do. SBCL answers this the other way round:
its `special-operator-p` is true of its own internal special forms, such as
`sb-c::%within-cleanup`, and `fdefinition` of one gives a function that
refuses to be called. Quokka now does the same (chapter 53), and a test asks
what every symbol of every system package names.

The same review found the cost of a long list. `(quokka::%` and Tab matches
every one of the 2,277 `%` names `QUOKKA` can see, and the world
worked out each one's kind and text and sorted them all, 28.5 million steps
for a list that shows forty rows. (Before the fault above was fixed, it
stopped at `%handler-case`, a third of the way in, and showed nothing.)
Most of the time went into the text, which decides by looking at each
character whether a name can be written plainly, then the sort and the
kinds. Now a list of more than 200 names keeps the shortest 200, found in
one pass that drops each name into a list by its length, and ranks only
those; the rest are counted, and the list ends with how many more there
are. The exact name is always among the shortest, and one more character
narrows the list. The beginning that Tab inserts is still checked against
every name that matched, so that inserting it never loses one. The same Tab
costs 3.5 million steps now. The step benchmark holds an ordinary `(mapc`
completion and one over a package of 2,300 names made for it, since
`QUOKKA`'s own names grow with every helper the library gains.

## Delimiters

A parenthesis with no partner is drawn bold and red until it gets one, and
with the caret next to a parenthesis, it and its partner are drawn bold and
green. This is Emacs's `show-paren-mode`, and nearly every code editor has
it. The red has a use beyond the colour: the outermost parenthesis of a
form stays red until the form is complete, which is exactly when Enter runs
it rather than starting a new line.

These marks follow the caret, so the page has to work them out alone, and
that raises the question of whose rules it uses. A parenthesis inside
`"("`, `; (`, `#\(`, `|a(b|` or `#| ( |#` is no delimiter, and a scanner
that only counts parentheses marks all of those wrong. We could have
written Common Lisp's standard syntax into the page. But a program can
change the syntax, with `set-macro-character`, and the page would never
know. So the world announces the syntax, worked out from its readtable,
as it announces keys:

```lisp
(:pairs "()" :quotes "\"" :escapes "\\" :bars "|" :comments ";"
 :block ("#|" "|#") :character "#\\" :terminators "\"'(),;`")
```

`editor-syntax` asks the readtable about each character. A character
whose reader macro is the standard `(`'s opens a list, one whose macro is
the standard `"`'s begins a string, and so on, so a readtable in which `[`
reads a list as `(` does gets `[` marked as an opening. A reader macro the
page cannot know the meaning of, one a program wrote, only ends a name.

Each opening is announced with the closing the page should match it with.
For the reader any closing ends any list, but a person expects `[` to be
closed by `]`, so an opening is paired with the closing that conventionally
belongs to it, `(` with `)`, `[` with `]`, `{` with `}` and `<` with `>`,
when that one closes, and otherwise with the first closing. A closing left
over only ends a name. At first the two lists were paired in the order of
their character codes, and the review after phase 5 found the case that
breaks: with `]` made to close and `[` given a reader macro of the
program's own, then `{` and `}` copied from `(` and `)`, the editor
announced `:pairs "(){]"`, and the page marked `{...}` as unmatched and
`{...]` as a pair.

The page runs a small scanner of its own with these rules after every
change and every move of the caret (`delimiters.js`). It is a second
reader, for delimiters only, and two readers can disagree. So the smoke
test reads sixteen awkward texts both ways, with the world's
`%source-complete-p` and with the page's scanner, and fails if they differ
about where a form ends. This is the same kind of check as the one that
holds the Lisp reader to the Rust reader (chapter 38).

Drawing the marks needed a trick. The editor is a `<textarea>` (chapter
97), because its caret, selection, undo and input methods work in every
browser, and a text area cannot colour single characters. So a layer
behind it draws the text, with the marked characters in coloured spans,
and the text area's own text is made transparent while its caret stays
visible. The two must line up exactly, so they share the font, the
padding and the wrapping, and the marks are bold only because the editor's
font is monospace, in which bold characters are as wide as regular ones.
Early web code editors worked this way. The alternative was
`contenteditable`, which makes the editor styled text but makes the caret,
selection and undo ours to get right; syntax colouring will probably want
it one day.

Red and green are the two colours that colour-blind readers most often
cannot tell apart, which is one reason the marks are also bold. The colours
are the theme's inks `+unmatched+` and `+matched+` (chapter 113), so a
theme can change either.

## Opening a name

Cmd-click on a name, Ctrl-click off a Mac, or Alt-. with the caret on it,
opens the name's definition in the inspector, which shows the definition's
text, its versions and what calls it. Alt-. is Zmacs's and SLIME's Meta-.,
moved to Alt for the reason Meta-p was. While Cmd is held, the name under
the pointer is underlined like a link, so you can see what a click would
open; the page finds the character under the pointer through the layer of
marks, which has the same text in the same places.

A name can have several definitions: one symbol can name a function and a
class. Then a short menu under the name offers them. A name with no
definition opens the symbol itself in the inspector.

The platform only finds the name. What opening it means is the
environment's choice, so the platform calls whatever function is in
`*name-opener*`, and the environment's inspector sets it. An application
built on the platform could open names differently, or not at all. The
issue also proposed a right-click menu for a name, and we left the right
press in an editor to the browser: its menu cuts and pastes, which a page
cannot do for itself without asking permission to use the clipboard.

## From the inspector to the source, and back

The first time we used this in earnest, after phase 6, we defined a
function, inspected its name, and found no way from there to its source:
the inspector showed the symbol's name, package and function, and stopped.
The definition was in the world, and Cmd-click reached it, but the
inspector, where a person looking at a thing naturally goes, did not lead
there (#321).

So the inspector's view of a symbol now has a row `definition`, or
`definitions` when the name has several, holding what `definitions-named`
finds; a view of a function has its name and the same row. A click on the
row opens the definition, with its text under the table, as Cmd-click does:

```lisp
(defun %definition-fields (name)
  (let ((definitions (if name (definitions-named name) nil)))
    (cond ((null definitions) nil)
          ((null (cdr definitions)) (list (cons "definition" (car definitions))))
          (t (list (cons "definitions" definitions))))))
```

Seeing the source invites changing it. *Edit*, in the inspector's bar,
and *Edit Definition* on a definition's menu, open the definition's text in
the definition editor, a viewer of its own, where Cmd-Enter installs the
changed version (chapter 131). *Edit* applies to a definition shown in the
inspector, to a function, through the definition that made it, and to a
symbol that names only one definition (`%inspected-definition`).

Our first version of the bar's *Edit* applied only while the inspector
showed a definition. The first time we tried it, on a function just
written, the inspector showed the definition's row and a grey *Edit*, and
it looked as if there were no way to edit at all. A person who inspects a
function means its source, which is why *Edit* reaches it from the function
and from the symbol.

### Editing in the listener's form

The definition editor came with phase 7. Until then, from #321 to #324,
*Edit* and *Edit Definition* put the definition's text in the listener's
form at the bottom, as Up puts an earlier form there, and gave that form
the focus, and Enter installed the new version. It replaced whatever was
typed there, as Up does, and did not apply while a form ran, since then the
form at the bottom was the running one. We chose that small step because
what it taught lasted: find the definition, change its text, install it.
It also showed what the listener lacks as an editor, one text at a time
and every Enter a run, which chapter 131 begins from.

## A race we had lived with

Trying completion in the browser turned up an old fault. We typed
`(mapc`, pressed Tab, chose `mapcan` and pressed Enter, then went straight
on typing ` #'list '(1 2))`. The completed name arrived, and everything
typed after Enter vanished.

This is a *race*: two things happening at once, where the result depends
on which finishes first. The world answered Enter by sending the editor's
whole new text. In the 15 milliseconds before that answer arrived, the page
had taken more typing, and the answer replaced it with the text as the
world had last seen it. The review of phase 4 had listed the same fault for
the newline Enter inserts in an unfinished form, and proposed numbering
every edit so that the world could tell which text its answer was based on.

We fixed it more simply, by changing what the world says. Instead of *the
text is now this*, it says *replace these characters with that*, and names
what it expects to find there:

```lisp
(defun replace-editor-text (editor start end string)
  (let ((text (editor-text editor)))
    (set-editor-text editor (%spliced-text text start end string)
                     :start (+ start (length string)) :notify nil)
    (%note-change editor (list :set :edit (list start end string (subseq text start end))))
    string))
```

The page applies the change to the text it has now, if the range still
holds what the world expected, moves the caret with it, and sends the
result back as an ordinary edit, which brings the world's copy up to date.
(`%spliced-text` is the text with STRING in place of the range. The page now
reports a person's typing as a change to a range as well, and numbers its
reports, for reasons of speed that chapter 114 tells.)
Typing after the caret leaves the range alone, so the change applies on top
of it. If the person has meanwhile changed the range itself, their typing
wins, and the world is told the page's text. This works because a person
types at the caret and the world's change is just before it; a general
answer to two people editing one text at once is much harder, and is not
needed here.

## Indentation

Lisp is read by its indentation. Nobody counts the parentheses of a
definition twenty lines long; the eye follows the left edge, where a body
sits two columns in from the form that owns it and the arguments of a call
line up under each other. So an editor for Lisp indents for you, and until
4 Dec 2026 ours did not. Tab only completed, and did nothing on a line with
no name before the caret, and Enter in an unfinished form put the next line
in column 0. We found it by typing a definition of several lines into the
listener and indenting every line with the space bar (#322).

We took SLIME's rule, which is Emacs with `tab-always-indent` set to
`complete`. Tab indents the line the caret is on, and only on a line that
is already indented right, with the caret past the indentation, does it
complete the name before the caret. Enter starts the next line at its
indentation, and drops the spaces on either side of the caret, so that no
line ends in spaces. Tab with a selection indents every line in it. We
considered a key of its own for indenting, which would have left Tab to
completion; but a line is indented far more often than a name is
completed, and a person who has used Emacs with SBCL presses Tab.

Where a line goes depends on the form it is in. SLIME's
`common-lisp-indent-function` has many rules, and we took the three that
the code in a book meets:

1. A form whose operator has a body indents the body two columns past its
   open parenthesis. The forms before the body are its *distinguished*
   forms, such as a `defun`'s name and lambda list. They line up with the
   first argument, or go four columns in when they start a line of their
   own, so that they stand apart from the body.
2. Any other call lines its arguments up under the first argument when that
   is on the operator's line, and under the operator when it is not.
3. A list that is data lines up under its first element: a quoted list, a
   vector, or a list headed by another list, a string, a number or a
   keyword, such as a `let`'s bindings or a property list.

Here are all three at work, as Tab leaves a definition typed flush left:

<!-- example -->
```lisp
(defun area (shape)
  (let ((w (width shape))
        (h (height shape)))
    (if (circle-p shape)
        (* pi w w)
        (* w h))))
```

The body of `defun` and of `let` is two columns in. The second binding
lines up under the first, since the bindings are data. And `if` has three
distinguished forms and no body, so its then and else line up under its
test. In the code the rules are the last `cond`:

```lisp
(defun %lisp-indentation (text line-start package)
  (let ((stack (%open-lists text line-start)))
    (cond ((eq stack :string) nil)
          ((null stack) 0)
          (t
           (let* ((list (car stack))
                  (column (%column-of text (car (car list))))
                  (elements (%list-elements list))
                  (operator (%list-operator text list package)))
             (cond ((null elements) (+ column 1))
                   ((null operator) (%column-of text (car elements)))
                   (t
                    (let* ((arguments (cdr elements))
                           (aligned (and arguments
                                         (%same-line-p text (car elements) (car arguments))))
                           (body (%indentation-body text stack operator package)))
                      (cond ((and body (>= (length arguments) body)) (+ column 2))
                            (aligned (%column-of text (car arguments)))
                            (body (+ column 4))
                            (t (%column-of text (car elements))))))))))))
```

The one thing the rules need to know is where an operator's body starts,
and that is why indentation is Lisp in the world and not JavaScript in the
page. For the Common Lisp operators it is a table, as SLIME keeps one
(`%standard-indentation`): `defun` has two distinguished forms, `when` one,
`progn` none. For any other macro it is where `&body` comes in its lambda
list, which the world keeps with every definition (chapter 84). To the
compiler `&body` means exactly what `&rest` means; the standard has both so
that a tool like this one can tell a body from a list of arguments (CLHS
3.4.4). So a macro is indented the way it is written from the moment it is
defined: `(defmacro with-card ((var name) &body body) ...)` has one
distinguished form and then a body. A name that nobody has defined yet is
guessed from how it starts, as SLIME guesses: one that starts with `def` as
a defining form, one that starts with `with-` as a macro with one
distinguished form. A few lists take their rule from where they stand. A
local function of `flet`, `labels` or `macrolet`, and a clause of
`handler-case` or `restart-case`, have a lambda list and then a body,
whatever their first element names.

To find the list a line is in, the world reads the text from its start up
to the line, with the readtable's rules, as `%editor-tokens` does for
completion (`%open-lists`). For each list still open it keeps where the
list opens, whether it is quoted, and where each of its elements starts. A
parenthesis inside a string, a comment or `#\(` is skipped. A line that
starts inside a string, a `|...|` name or a block comment is left as it is,
since its spaces belong to the text.

Moving the caret needed one trick. When Tab indents a line whose caret is
inside the old indentation, the caret should end up after the new one. The
page moves a caret that lies inside a replaced range to the range's end,
and leaves a caret at the range's start where it is, as the last section
described; a caret at the very start of the line would be at the start of
the old indentation and would stay there. So Tab replaces from the newline
before the line. The caret is then inside the range and lands after the
new indentation, and the page needed no change. Enter has the same problem
when the spaces after the caret are replaced too, and its range starts a
character early, with that character put back. A selection that Tab
indents is replaced as one range, so one that starts inside its first line
ends as a caret after the last; keeping it would need the page to be told
where to put the selection, which it cannot be yet.

## Two traps in the library

We made two mistakes on the way, and the library sets both traps for anyone
who adds to it.

The first version of completion failed at once, saying that the function
`SYMBOL` was undefined. The code called `do-symbols`, the standard macro
for visiting every symbol in a package, and `do-symbols` is defined in
`packages.lisp`, the last file of the library. When `ui-editing.lisp` was
compiled, earlier in the build, `do-symbols` was not yet a macro. The
compiler therefore took `(do-symbols (symbol package) ...)` for a call of a
function named `do-symbols`, whose first argument was the call
`(symbol package)`. A library file can use only the macros of the files
before it, so completion calls the function `do-symbols` expands into.

The second was a name. The completion command was first called
`%complete`, and the channels library (chapter 92) already had a
`%complete`, of three arguments, which it calls when a channel operation
finishes. Ours replaced it, and the first listener form that waited on a
channel failed. Every `%` name in the library shares the package `QUOKKA`
with every other, which is why the project's notes say to search `lisp/`
before naming a helper. We had searched for `%completion`, not for the shorter
name. Ours is `%complete-name` now, and since the review after phase 5 a
script does that search for every name before each commit (chapter 45).

## What did it cost?

No Rust: the help is Lisp in the world and JavaScript in the page, and the
machine did not change. The rebuild compiles every form of the system, and
the new forms took it over the step budget it is given, so the budget went
from 150 to 200 times an ordinary form's; a rebuild then took a little over
750 million steps (chapter 41 follows the number since). Each listener entry works out its editor's syntax when
it is made, about a millisecond. Completing a name that is one letter long,
with 130 candidates, took 72 milliseconds natively at first; most of that
was the printer writing each candidate's name, and a name made only of
letters, digits and the usual punctuation is now lowered to lower case
directly. Listing the symbols a package can see still takes 18
milliseconds a time, which the next round of speed work looks at. Matching
the 2,277 `%` names is now most of the 3.5 million steps that
`(quokka::%` and Tab costs.

Indentation added no Rust and no JavaScript. Enter in the listener already
asked the world whether the form was finished, so indenting the new line
costs no round trip of its own. Each line read costs the text from its
start: about 24,000 steps after five lines of a definition, and 64,000 at
the end of a thousand characters, both in the step benchmark. Tab with a
selection reads the text again for each line, so it grows with the square
of the length; for a definition that is nothing a person notices, and a
whole file indented at once would want the lists of one line carried to
the next.

## What is still missing

Several things were proposed and left for later:

1. The lambda list of the function being called, shown while you type its
   arguments, as SLIME's autodoc does. It would use the same lookups and
   the same anchor under the caret.
2. Searching back through the history as you type, readline's Control-r.
3. Completion as you type. We chose Tab only, since a list that opens by
   itself is noise for a beginner reading a book beside the screen.
4. Syntax colouring, which wants `contenteditable` or a renderer of its
   own.
5. Delimiter pairs other than the standard ones. A program that writes its
   own reader macro for `[` cannot yet tell the page that `]` closes it.
6. Indentation a program chooses for itself. A macro written with `&rest`
   where `&body` was meant, or one with a shape of its own such as `loop`'s
   clauses, cannot yet say how it is indented, as SLIME lets a symbol carry
   a `common-lisp-indent-function` property.
