# An application as a web page

> *Where this fits.* Chapter 139 wrote a system out as files, which someone
> who has Quokka can load. This chapter gives the same program to someone
> who does not, and does not know Lisp either. They get one HTML file, open
> it with a double click, and play. You will see how a second world is made
> for the program to live in, and what a page needs so that it can run from
> a disk with no server behind it.

*Status: done, the second half of step F of phase 7 (#329). What a person
does in an exported page is not kept when they close it (#344).*

## One file

You have finished the Tower of Hanoi and want your sister to try it. She
has a browser, like everyone, so the program can go to her as a web page:

```
Export As Web Page hanoi
```

The browser saves `hanoi.html`, 1.5 MB. She opens it and sees the puzzle,
its *Back* and *Forward* buttons, and nothing of the environment it was
made in. Nothing was installed and nothing is fetched from the network. The
file holds the whole of it: the machine as WebAssembly, the program's
world, and the scripts that draw.

We had a second candidate, a folder with the page, the machine and the world
as files of their own, packed in a zip archive. It is smaller by a quarter,
because bytes do not have to be written as text, and a web server would let
browsers keep the machine from one visit to the next. But it needs that web
server. A page opened from a disk may not load WebAssembly from the file
beside it, since the browser takes every file on the disk for a different
site. Your sister would see an empty page.

## Taking away or building up

The world you work in is 6.9 MB. It has the puzzle in it, and also the
listener, the inspector, the browser, the text of every definition, your
half-finished experiments and whatever your variables hold. The page should
have the puzzle and what the puzzle runs on.

Our design, written before any of this existed, was to copy your world and
remove what the puzzle does not need. That is
[tree shaking](../glossary.md#tree-shaking): start at the main view, keep
all that can be reached from it, and drop the rest, as the garbage collector
does. LispWorks sells a tool that does this and calls it *delivery*. It has
two weaknesses. A function that is found only by its name, through
`(funcall (intern name))`, is reached by no reference, so it is dropped, and
the program fails when that line runs on someone else's computer. The other
weakness is the reverse. Whatever is reachable by accident is kept. If the
puzzle's viewer had a slot with a list of recent things in it, your sister
would get the recent things.

So we build up. The export makes a new world and loads into it the files
that chapter 139 writes. What is in the page is what the files say, and you
can read the files. SBCL programs are usually delivered in this way too, by
starting a new Lisp, loading the system and saving the result.

Building up also tests the program. Suppose that while you worked you had
defined `clamp` in `CL-USER`, and the puzzle calls it as `cl-user::clamp`.
In your world that works for ever. In the new world there is no such
function, and if the program needs it to load, the export stops and tells
you on the command line. (If it is only called later, your sister finds out.
Chapter 85's `who-calls` could warn about it, and does not yet.)

## A world without the environment

A new world could be a copy of the one every person starts with. For the
puzzle that would carry a listener, a debugger's screen and a browser that
nobody can open. A browser page cannot build a different one, because the
cold build of chapter 32 needs the interpreter, which is not in the page. So
we build two worlds on our own computer and ship both. The second is made
from the same sources, without the ten files that are the environment:

```rust
pub const ENVIRONMENT: &[&str] = &[
    "listener.lisp",
    "inspector.lisp",
    "definition-editor.lisp",
    "browser.lisp",
    "package-text.lisp",
    "help.lisp",
    "history.lisp",
    "export.lisp",
    "journals.lisp",
    "rebuild.lisp",
];
```

The world made from the rest is 3.6 MB. The files left out are less than
half of the difference: chapter 118 found that nearly 2 MB of a world is the
text of the system's own definitions, which only the environment shows, so
this world does not record it. The compiler and the reader stay. We decided
that in the design, because a program is allowed to call `eval` or `compile`,
and it saves us from ever having to explain that an exported program has a
smaller Lisp in it.

Leaving ten files out sounds as if it had to break something, and we counted
what it broke: seven names. The command loop called a function in
`journals.lisp` when it started, one in `history.lisp` after each event, and
so on. The rule that the platform knows nothing about the environment was
written in the design long before, and in seven places it was not true. Some
of the seven calls are now made through a variable, which is nil in a world
that has nothing to put in it:

```lisp
  ;; What the journals hold that the snapshot does not (#209).
  (when %loop-start-function (funcall %loop-start-function))
```

For what the page has to say to the environment we used a generic function
instead. `%host-event` has a method that does nothing, and `history.lisp`
adds one for the list of save points.

Which names are still wrong cannot be seen by building the world, since a
call in Lisp looks its function up when it is made and not before. The build
of a world with a missing function succeeds. So a test reads the sources:
`an_application_world_calls_nothing_it_lacks` collects every name the ten
files define and looks for them in all the others. We had made the count of
seven with a script written for the purpose, and thought we were done. The
test found an eighth. The report of the error that says a private object
cannot be exported called a function in `export.lisp`.

Two of the functions left out are not ours to leave out. `inspect` and `ed`
belong to Common Lisp, and they were in the inspector's file and the
editor's. We had promised the program the whole language, so they are
defined again for the smaller world, where `inspect` describes the object in
text and `ed` says that there is no editor. The same test now checks that
no other name of the standard is lost.

They are in the one file that is added in place of the ten,
`application.lisp`. It also removes the commands a program's user has no use
for, such as *Split*, and says what happens when the program fails, which we
come to below.

## Making the page

When you type the command, your world does what *Export System* does, and
sends the files to the page in one message. The page starts a second machine
with the second world in it. Your own world goes on running in the first.
The two share nothing, and the page gives the second one a form to
evaluate, as a person would type it:

```lisp
(quokka::%install-application "hanoi" '(("hanoi/system.lisp" "…") …))
```

This puts the files on that world's file host (chapter 128), loads
`hanoi/system.lisp`, which loads the others, takes the files away again and
notes that this world starts with the system `hanoi`. Then the page saves the
world as an image, as it saves yours every few minutes, and that image is
the program.

A program that loops for ever while it loads would keep the second machine
busy for ever, and *Stop* reaches only your own world. So the page gives up
after two minutes and says so.

A world that has just evaluated a form remembers it. The variable `+` holds
the last form typed at a Lisp prompt, and `*` its value, and here the last form
is the whole text of the program. Nothing secret is lost by shipping it, but
we would have sent every program twice, so the variables are emptied before
the image is taken.

The three parts are bytes, and HTML is text. Each is compressed with gzip,
which browsers can do by themselves since 2023, and written in base 64,
where three bytes become four letters. The world shrinks from 3.6 MB to
0.8 and grows again to 1.1.

The scripts gave us more to do. An exported page needs seven of them, and most
begin by importing what it needs from the others. A script in a page opened
from a disk may not import a file, for the same reason that it may not load
the machine. They have to become one script. Putting one after the other
fails as soon as two of them have a private function of the same name. The
usual answer is a **bundler**, a program that wraps each file in a function
so that its names stay inside, and there are good ones. All of them are
larger than Quokka's page. Ours has to understand only the few forms of `import`
and `export` that our own files use, and it stops with an error at any other:

```js
    const left = /^(?:import|export)\b.*$/m.exec(body);
    if (left) throw new Error(`${path}: cannot bundle "${left[0]}"`);
```

## When it fails

If a command signals an error in the environment, the viewer shows the
message in red and goes on. You are its programmer, you can look at what
happened, and you would be annoyed if your tile were gone.

Your sister cannot look at anything. If the program goes on after an error,
it goes on in a state you never thought of, with a red line in Lisp's words
across it. So in an exported page an error that nobody handles stops the
program. The page shows a plain message with two buttons: *Restart*, which
starts the world in the file as it was when you made it, and *Save a report*.

The report is a text file she can send you. It has the error and the functions
that were running, the innermost first:

```
small stopped.

SIMPLE-ERROR: no such card: 2

Running, the innermost first (what they were called with is left out):
  INNER
  %CALL-COMMAND
  %RUN-COMMAND-ON
  %RUN-KEY-COMMAND
  %DISPATCH-EVENT
```

and four more lines of the command loop. (`small` is the program our tests
export, and its command `fail-now` is missing from the list because it ended
in a tail call of `inner`, chapter 10.)

A backtrace in the debugger shows each call with its arguments, and you would
like to have them. But in the Rolodex the argument is a card, with a
name and a telephone number, and your sister may not think about that when
she presses *Save a report*. So they are left out, and the report says so.

An error in a thread stops the program too. It would be easy to let it pass,
since the thread is gone and the screen still works. SBCL, when it is started
without a debugger, ends the whole program for an error in any thread, and we
do the same.

A reviewer asked what a full heap would do, and the answer was nothing that
your sister could see. Running out of memory is a condition too, but Common
Lisp does not count it among the errors: it is a `storage-condition`, and the
command loop handled errors only. The program was dropped, the machine
started the command loop again, and it went on from whatever was half done.
The loop now handles both. That is still not enough for a function that
calls itself for ever, whose stack fills the heap so completely that there
is no room to run a handler. In an exported page, therefore, a command loop
that starts a second time takes that as a sign that the first one ended
badly, and stops the program.

A program can also fail before there is anything on the screen, if its main
view cannot be made. We nearly missed this. The first Rolodex we exported
opened with two empty tiles and no message. The mistake was in our test, which
had named a main view that does not exist. But the command loop had started,
failed, been started again by the machine, found its two empty tiles from
the first attempt, and shown them. A start that fails now clears away what
it made, so that the second attempt fails as well, and after the third the
page says that the program could not start, and why. The export checks for
the missing class, so that you hear about that one before your sister does.

## Giving away the workshop too

Your sister may turn out to be curious. *Export As Open Web Page hanoi*
makes a page of 2.7 MB with the whole environment around the puzzle. It
starts with the puzzle in front, on a desktop of its own, and behind it is
a listener. She can open the definition of the viewer, change a colour
and see it change, and *Export System hanoi* in her page gives her files that
you can load.

These are two commands, and the tutorials had promised one with an option,
`Export System hanoi As Web Page :locked`. It reads well, but the command
line finds a command by how the line begins (chapter 112), and here the
name of the system is in the middle.

We call the first kind *locked*, and it is locked as a shop is, not as a
safe is. There is no listener in it, but whoever has the file has the
compiled program and can take it apart. Do not put a password into one.

## What did it cost?

The machine did not change, and the cold build gained a list of files and a
flag. What cost most was in the page. The loop that calls the machine,
draws, and sets a timer when a process sleeps was written into Quokka's own
page, tangled with the code that keeps worlds in storage. An exported page
needs the loop and none of the storage. A second copy would have been quick,
but this is code we have had to repair before: a batch of messages the page
could not read once left it standing still until the person did something
(#240). It is now `runner.js`, and both pages use it.

In the environment, redrawing a tile's frame takes 2% more steps, since a
command in the bar can now be one that is shown only while it applies. In an exported
page a *Close* button that can never be pressed would be the only thing on
the screen that is not the program.

Two tests hold all this. `scripts/export-page-test.mjs` makes pages of both
tutorials in a few seconds and plays them without a browser, and it checks that
the name McCarthy is not in the Rolodex's world. `scripts/smoke-export.mjs`
does what you would do: it types a small program into Quokka in a real Chrome,
exports it, opens the saved file from the disk and presses a key.

## What is still missing?

An exported page forgets. Your sister can fill the Rolodex with cards, and
they are gone when she closes the tab. The environment keeps its worlds in
storage the browser gives to a site, and a file opened from a disk is not
quite a site: whether it has storage, and whether another file on the same
disk can read it, differs between browsers. We have not decided what to do
about it (#344).

An open page cannot make another web page, because it does not contain the
second world. And a page is made for the version of Quokka it was exported
from: it will go on running as it is, but a repair in Quokka reaches it only
when you export it again.
