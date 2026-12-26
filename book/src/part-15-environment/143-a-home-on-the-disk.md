# A home on the disk

> *Where this fits.* Chapter 138 gave a system commits and chapter 139 wrote
> one as files, which was a trip in one direction: a file changed by someone
> else had no way back but loading it whole. This chapter keeps a system's
> files and its definitions in step, in both directions, so that a program
> written inside Quokka can live in a Git repository and be worked on by
> people who have never opened Quokka. You will see how to tell which of two
> texts was changed, and why a Lisp file cannot always be read.

*Status: done, step G of phase 7 (#330), in the terminal. A world in a
browser has no disk to write to. Quokka's own `lisp/` is not kept this way
yet.*

## A directory for a system

A program in a world is a set of definitions, and the world is where it is
true. The rest of the programming world keeps programs in files, and has built
good things on them: Git, code review, search, other people's editors. A
system can have a **home**, a directory that holds its packages as files, one
for each, as an export writes them:

```text
$ quokka --allow-write . world.qi
quokka> (set-system-home "shop" "shop")
"shop/"
quokka> (commit-system "shop" "First")
Written: shop/shop.lisp, shop/system.lisp.
#<COMMIT shop 1 "First">
```

From then on each commit writes the files of the packages it changed. The
other direction is a call of its own. After a `git pull`, or an afternoon in
another editor, `(read-system-home "shop")` installs what was changed in the
files, and only that:

```text
quokka> (read-system-home "shop")
shop: 2 definitions read, 0 removed.
```

Smalltalk systems made the same journey. Pharo keeps its code in an image, as
Quokka does, and its tool Iceberg writes one file per class into a Git
repository and reads them back.

The home is not part of the `define-system`. We first thought of a clause
for it, beside `:packages`, but a directory is a fact about one person's
computer, and the `define-system` is in the files that everyone shares. So
the world remembers it, on the system object, next to its commits.

## Who changed it?

Say the world has `(defun price (x) (* 2 x))` and the file has
`(defun price (x) (* 3 x))`. One of them is newer, and nothing in the two
texts says which. If the file was changed, reading should install it. If the
world was, reading must leave it alone, or it would undo the work of the
afternoon.

A third text settles it: what the definition was when the two last agreed.
The world keeps every file's text as it last wrote or read it, and we call
that the file's **base**. Whichever side differs from the base is the one
that was changed. This is a *three-way merge*, which the Unix tool `diff3` does,
and Git whenever you merge a branch. For one definition the rule has three
cases:

1. If the file says what it said before, or what the world says, there is
   nothing to do.
2. Otherwise the file was changed. If the world still says what the base
   says, the file's text is installed.
3. What is left was changed on both sides, to different things, and only a
   person can say which to take.

Git asks the same question of lines, because lines are all it knows. Two
people who add different functions at the end of one file get a conflict from
Git, although neither touched the other's work. We ask it of definitions, so
they do not.

A conflict stops the reading before any definition is installed, and lists
every one it found:

```text
quokka> (read-system-home "shop")
; Changed both here and on the disk, differently: (defun price (x) (* 3 x)).
  No other change was read. (read-system-home "shop" :conflicts :file) takes
  the files' versions of these, and :conflicts :world keeps this world's.
```

We could have installed the rest and left only the conflicts, as Git leaves
its markers in a file. But a world is running while you decide. Half of a
colleague's change, the callers without the function they call, is a program
nobody wrote.

## Changing a file without printing it again

An export prints a package from its definitions, and our first idea was that
a commit would do the same. Then we looked at what is in a real file. There
is a licence at the top. There are headings, `;;; ---- Taxes ----`, between
groups of functions, and a space somebody put before a comment. The world
has records of definitions, and none of these is one. The first commit would
have deleted them all, and a diff in which every line has moved tells a
reviewer nothing.

So a commit does not print the file. It takes the base, finds the stretches of
text that are definitions, and replaces the ones that changed:

```lisp
(defun %patched-text (file definitions careful)
  ...
      (dolist (definition definitions)
        (let* ((key (definition-key definition))
               (text (%home-text definition package careful))
               (fixed (or (%own-package-key-p key package) (made-p key)))
               (slot (cond ((not (gethash key held)) nil)
                           (fixed (gethash key held))
                           (t (pop free)))))
          (cond (slot
                 (unless (equal text (second slot))
                   (push (list (third slot) (fourth slot) text) edits))
                 (unless fixed (setq after (fourth slot))))
                (t (let ((at (or (if (made-p key) (fourth (car (last stretches))) after)
                                 (length base))))
                     (push (list at at (format nil "~%~%~A" text)) edits)))))))
    (%apply-edits base (nreverse edits))))
```

The definitions in the base are treated as slots, with fixed text between
them. The slots are filled in the world's order, so a definition that has not
changed goes back into its own slot, letter for letter, and one that is new is
put after the definition it follows in the world. If you changed the order of two
definitions, they change places and the headings stay where they were. That
is not always what you meant, since a heading may belong with one of them, but
nothing in the text says that it does. Reading leaves your order alone, unless
the order in the file is what was changed.

The test for this edits a file by hand, adding a licence, a heading, two blank
lines too many and a comment at the end of a line, and then commits a change to
one function. What comes out must be the edited file with that function
replaced and nothing else.

A commit is also careful the other way round. If a file on the disk is
no longer its base, somebody changed it and the world has not read the change,
so the commit is refused and says to read first. It is refused before the
commit is recorded, because commit 7 in the history viewer should mean that
version 7 is in the repository.

## What is in a file

Our first version had a rule we did not notice we had made: the file of a
package contains the definitions that belong to the package. An export makes
it true, so it was true in every test. When we had the code reviewed, four of
the mistakes that came back were this one rule, broken by a person's file:

1. A package can be made with `make-package`. An export then writes a
   `defpackage` for it, which the world has no definition of. The second
   commit found something in the file that the world did not have, took it
   for removed, and deleted it.
2. A method for another library's generic function belonged, by its name, to
   that library. Written by hand in `shop.lisp`, it was read, and then cut
   from `shop.lisp` by the next commit as somebody else's.
3. A `progn` of two functions in the file defines both, and they are not to be
   written a second time. We took every definition without a text of its own
   to come from such a form. One made by a `progn` typed at the prompt was then in
   the world, in the commit, and in no file.
4. A definition moved from one file to another was new in one and gone from
   the other, so it could be installed and then removed.

All four lose something without a word, and a commit is the last place where
that may happen. So the file now decides. A definition is written in the
file that holds it, and only one that no file holds goes to its package's.
The world notes, with each base, what it had no definition for, and cuts from
a file only what it once had and has no longer. What a `progn` or a macro
makes is found by looking into the form.

The second version had a mistake of its own in that note. Remove `total` here,
then read a colleague's change to `price`. The new base still contains
`total`, since the file does, and the world has no definition of it, so it
was noted as one the world never had. The removal was forgotten, and the
next commit left `total` in the file. The note now remembers what the base
before it said: what the world had then, and has not now, was removed.

Letting the file decide was not enough for the second mistake. The method
stayed in the file now, but a commit still asked which definitions belong to
the system, and was told that this one does not. If the method was all you had
changed, there was "nothing to commit". Typed at the prompt, where no file
holds it, it reached neither the commit nor a file. The answer itself had to
change, so a method written in one of a system's packages belongs to that
package now, whoever's function it is for (chapter 132).

## Moving and wrapping

A person who edits a file also moves things, and here the reviewers found
three more ways to lose a definition. Cut a `progn` of two functions out of
`shop.lisp` and paste it into `base.lisp`, and both functions were removed
from the world. We had asked whether any other file makes them, and looked at
the other files' bases, which say what was there before. The move was only to
be seen by comparing new with new, so every file on the disk is looked
through before anything is removed.

The second is the removal that was forgotten, once more. You remove `total`
here, and a colleague moves it to another file. That is a conflict, and you
keep your side. But the note about what the world once had was made for
each file from that file's last base, and in the other file `total` was new.
What was removed here is now worked out for all files together.

The third needs one line in an editor:

```text
(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun price (x) (* 2 x)))
```

This makes a function available to macros while the file is compiled, and
it is a common thing to put around a function you already have. To us the
definition had gone from the file, and a form had appeared that defines
nothing by name. So `price` was removed, the form was reported as not run, and
the program was without a function that both sides agreed on.

Our first repair compared the form in the file with the one in the world, and
kept the function if they were equal. That is not a question Lisp answers
well. Two vectors with the same numbers in them are not `equal`, so a table
of sizes was still removed, and with it the data in the variable. The world
has a better question to ask, the one this whole chapter is built on: who
changed it? If you have not changed `price` since the last base, it is in that
form now, whatever the form says. It stays in the world and is not written a
second time. If the form does not look the same, the world says that it was
not run, and you load the file.

If you have changed `price`, both sides did something to it, and that is a
conflict. With `:conflicts :file` nothing is taken yet, since the form is not
run, and yours stays in the world until you load the file. Keep yours, and it
is written at the end of the file.
Our first repair put it where new functions go, after the one it follows in
the world, and that was above the form. When the file was loaded, the form
came later and brought the old `price` back. The test had looked for our
version in the file, and found it.

There is a test for each of these in `crates/quokka/tests/home.rs`, and each
fails on the version it was found in. All our first tests began with files
Quokka had written; these begin with files a person has edited.

## The pull that could not be read

All of this worked in the tests, which had one package. Then we tried what a
colleague does on an ordinary day. They wrote a function `twice` in the
package `base`, exported it, and used it in the package `shop`:

```text
quokka> (read-system-home "shop")
; shop/shop.lisp does not read: The symbol "TWICE" is not external in the
  BASE package.
```

A C file can be parsed by itself. A Lisp file cannot, because the reader
turns names into symbols as it goes, and which symbol `base:twice` is, or
whether it is one, depends on the packages as they are at that moment (chapter
36). We read all the files before installing anything, to find the
conflicts first, and at that moment `base` did not export `twice`. The export
was in the other file, which we had read and not yet run. A commit would not
help, since it refuses to write over files it has not read, so the system was
stuck until someone typed the new `defpackage` in by hand.

The fix is the order every Lisp build uses. The packages' own definitions
are read first, each file only as far as its `defpackage`, and installed. The
rest is read after that:

```text
quokka> (read-system-home "shop")
Read first, since the rest is read by them: the definitions of BASE, SHOP.
shop: 5 definitions read, 0 removed.
```

This costs us a little of the promise made above. If there is a conflict in
the rest, the package definitions are installed already. They only
make names available, they are no part of the conflict, and reading again
finds them done, so we print a line and leave it at that.

The same mistake had a second half, which we found by asking when else a file
is read. A commit read the *base* again to find the definitions in it. Remove
`twice` in the world, together with its export, and the base, which still says
`base:twice`, no longer reads either, so the commit that would have removed
it from the file failed. The base is now cut into its definitions once, at
the moment it is written or read, when the text and the packages agree. The
world keeps the pieces. And a definition whose text no longer reads is
printed from its form, which knows the symbol whatever is exported, as
`base::twice`.

## Permission to write

Until now nothing a world did could change your disk. A world is a file that
people send each other, and opening one runs its code, so the terminal
program lets it read the directory it was started in and nothing else
(`docs/design.md`). Writing had to be allowed for this step, and we did not
want the answer to be "always".

`quokka --allow-write DIR` names a directory a world may write in, and without
it there is none. This way of giving a program its rights, by handing it the
things it may use, is called *capability security*; WebAssembly's system
interface does the same with directories.

A directory you may write in is more than it looks, though. If it is a Git
checkout it contains `.git/hooks`, whose files Git runs by itself, and it
probably has a `Makefile`. A world that may write those can run anything at
all, a day later and in your name. So the grant is narrower than a directory:
only files whose name ends in `.lisp` are written, and nothing in a directory
whose name begins with a dot. A Lisp file can do harm too, when somebody
loads it, but it is what you asked for, and it is in the diff you look at
before you commit.

A name is judged by where it leads, as for reading, once `..` and symbolic
links are followed. Writing adds a difficulty, because the file may not
exist yet and neither may its directory, and a path that does not exist cannot be
followed. The program follows the part that does exist, and requires that the
rest is plain names, which lead nowhere else.

The file itself is written beside the old one, under another name, and
then renamed. A rename is a single act of the file system. If the disk is
full, or the computer stops, the old file is there or the new one is, and
never half of one.

This is the only part of the step in Rust: one primitive, `%write-source`,
that leaves a request for the host (chapter 31), and the host's
answer to it. The rest is `lisp/library/file-sync.lisp`.

## What did it cost?

Reading is slow. The Lisp reader is written in Lisp and takes about
20 microseconds for each character, and a commit reads every file of the
system once, as it is about to be, to be sure that it reads. For a package of
three hundred functions, 68 kilobytes, that is a second and a half, many
times what a form is allowed before the terminal gives it up. A plain commit
of the same package runs into that limit too. A world with a system of any
size is started with `quokka --budget 0`, which takes the limit away.

The world keeps the text of each file twice, once as its base and once in the
definitions themselves. For a program of a few hundred kilobytes that is not
worth saving. It also means that a world that has lost its base, because it is
a new one, needs a moment of care: load the files, name the home, and read
once. Everything in the files is then what the world has, and nothing is
installed.

## What is still missing?

A new package that comes with a pull is not loaded for you. The world says
that the system names a package, or `system.lisp` a file, that it does not
have, and refuses to commit until you have loaded it, since `system.lisp` would
otherwise be written without it. If your `define-system` is in none of the
system's own files, you add the package to it as well. A
package taken out of the system leaves its file behind, for you to delete.
A form that defines nothing, such as a `push`, is reported when it appears in a
file, and not run, because we cannot know whether it was run before. That
goes for an `(export ...)` too, so a symbol exported that way, and not in the
`defpackage`, is one you export by hand before the other files read. A
constant or a structure taken out of the file stays in the world, since Common
Lisp has no way to undefine one, and the next commit writes it again. If two
files hold two different versions of one function, the world has the one that
was read last, and the next commit puts it in both. If you change a function that
a `progn` in the file makes, and do it with another `progn` at the prompt, the
world has no text for either, takes them for the same, and does not write
yours. If somebody changes the inside of a form the world has already read, and
you change the same function here, there is no conflict either: the form is
reported as new and not run, and your version goes after it. And a function whose name belongs to
another library, `(defun lib:render ...)`, is still the library's: it is written
to the file that holds it, but a commit does not have it. Changes
someone makes to `system.lisp` or `values.lisp` are not read back, which is
said too; the world writes both from the rest.

The commands are Lisp calls. A browser has no disk for a world to write to,
and a world with a home that is opened in one refuses to commit until
`(set-system-home "shop" nil)` takes the home away. So the
environment has no buttons for this, and a conflict is a list in the terminal
where it could be two texts side by side. And Quokka's own sources are still
edited as files, and loaded into the world by a rebuild.
