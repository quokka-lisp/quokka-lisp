# The system reads its own source

> *Where this fits.* Chapter 84 taught a world to keep each definition a
> person makes together with its text, so that the environment can show
> where something lives and change it there. The system's own definitions
> were left out, because the build does not load its files the way a person
> does. This chapter records them too, so that a world downloaded into a
> browser, with no files beside it, can show the source of `mapcar` as
> readily as the source of a function you wrote a minute ago. It finishes
> step G of phase 5.

*Status: done, the fourth sub-step of step G of phase 5 (#209), issue #151.*

## A world with no files

One of the environment's use cases is *find where something lives*: you
see a prompt on the screen, ask which function drew it, and open that
function to change it. Chapter 96 made the first half work in the browser,
since every output record knows the function that drew it. The second half
did not. Asked for the lambda expression of `listener-prompt`'s methods, or
of `mapcar`, the world said it did not know. On a desktop the text is in
`lisp/library/` and could be fetched, but the browser page has only
`world.qi`, and its host answers every request for a file with *not found*.

The review after phase 4 (chapters 101 to 103) listed three ways out
(#151). We could record the
text of every system definition in the image; we could keep only each
definition's file and position and serve the `lisp/` files beside the
world, fetching on demand; or we could embed the sources in the wasm
binary. The second was recommended, as the cheapest in memory. We chose the
first: a world should carry what it needs to explain itself, and a world
copied to another machine, or kept in a browser's storage for months,
should not depend on a directory of files of the right version sitting
next to it.

## Reading everything twice

The plan was simple. Once the library is loaded, hand the world the text of
every system file, the prelude, the compiler and the forty-odd library
files, and let it read each with its own reader, recording each defining
form with its text exactly as `load` does (chapter 84). The warm rebuild
(chapter 41) would do the same with the files it had just read, so that a
rebuilt world records the same things as the one it was built from.

The first build with that code ran out of its step budget. The sources were
then 1.34 million characters, and timing the Lisp reader on `clos.lisp` showed
about 11 microseconds a character: 15 seconds added to every build and
every rebuild, and the test suite builds worlds many times.

But both builds already read every form of every file once. The cold build
reads them with the Rust reader, to compile them; the warm rebuild reads
them with the Lisp reader, for the same reason. All that was missing was a
note of where each form began and ended. So the warm rebuild's
`%for-each-form` now returns, for each file, its name, its text and a list
of `(form start . end)`, and the cold build reads the files a second time
natively, where it costs milliseconds, to make the same lists. Both hand
those lists to `%record-system-definitions`, which records each defining
form from its place:

```lisp
(defun %record-system-definitions (sources)
  ;; A rebuild records afresh: a definition gone from the files goes.
  (clrhash %system-definitions)
  (let ((*package* %quokka-package))
    (dolist (source sources)
      (let* ((name (car source))
             (text (car (cdr source)))
             (limit (length text)))
        (dolist (span (cdr (cdr source)))
          (%record-system-definition (car span) name
                                     (list text (car (cdr span)) (cdr (cdr span)) limit)))))))
```

A system definition keeps its text but not its form: keeping both would put
the library in the image twice. `definition-form` reads the form back from
the text, in the package it was read in, on the rare occasion someone asks
for it, which is how `function-lambda-expression` now answers for
`mapcar`. `documentation` looks in the same form for a string, and for
`mapcar` it finds none and answers nil, because the library explains
itself in comments, and a comment is not a documentation string.
`definition-form` reads with the standard readtable and base, the syntax
the library is written in. At first it used whatever was in force,
and the review after phase 5 found that under a readtable whose case is
`:preserve` the definition of `1+` came back as `(|defun| 1+ ...)` (#267);
replaying a journalled definition had the same fault and the same fix.

The first full test run found one more thing. `who-calls`, `all-definitions`
and the marking of stale definitions after a `defmacro` walk every
definition there is, and there were now 2,800 more of them, none with any
references to find; `who-calls` ran out of its step budget sorting them. So
the system's definitions live in a table of their own, which
`find-definition` consults after the person's. If you redefine a system
function, the system's version becomes the first version of yours, text
and all. `%record-system-definitions` empties that table before it fills
it, so that a definition the warm rebuild no longer finds in the files is
gone from it too.

## What the text weighs

Recording the text made the image grow from 3.1 MB to 6.0 MB, three times
what #151 had estimated. Chapter 37 had packed constant strings eight
characters to a word, but only when every character is Latin-1, the first
256 characters of Unicode. Text with anything else in it is stored one
character to a word, eight bytes each. The library's comments are written
in ordinary English typography, with em-dashes and arrows, and a sixth of
the recorded text was in definitions holding at least one such character.

So a packed string can now hold two bytes a character, which covers every
character below U+10000, the whole of Unicode's Basic Multilingual Plane.
A flag in the word that holds the count says which width a string has. Only
`string_length`, `string_char`, the allocator and the heap's verifier know
the two layouts, as before, and the flag is a bit that was always zero, so
images made before it still load. With it the world was 5.1 MB: about 1.3 MB
of text and 0.6 MB of definition objects and their keys. The library has
grown since, and the browser's world was about 6 MB on 4 December 2026.

## Two faults the recording found

Comparing what the two builds recorded showed the first fault. The
definition of `1-` ended with the comment that introduces `oddp`, the next
definition in the file. Chapter 84's rule is that a comment at the end of a
definition's last line belongs to it. But `read`, given a top-level form,
also takes the one whitespace character that follows it, as SBCL's does,
and when that character is the newline the position after the form is
already the start of the next line. A person's file loaded with `load` had
the same fault. `%trailing-comment-end` now looks no further when the
character before the form's end is a newline.

The fixpoint found the second: the test that rebuilds a world twice and
expects C2 and C3, the second and third generations, to be the same word
for word (chapter 42). They now differed by 22 conses. Counting the conses
behind every global variable in both worlds pointed at
`%method-initargs-cache`, a memo `make-instance` keeps of which initargs a
class accepts. Its entries are found by `eq` on a list that is a constant
of the calling function. A rebuild compiles that function again, its new
constant is a different list, and so each generation added an entry and
kept the previous one. Nothing in a rebuild had used that cache before; recording
definitions makes `definition` instances, and so it showed. On a miss the
cache now drops every entry computed before the current dispatch epoch.

That made the generations the same size, but not the same: three words
had swapped places. Three caches, `%constructors`, `%method-initargs-cache`
and `%plain-class-cache`, now each held one entry, for the `definition`
class, in a table hashed by the class's address, and which bucket an entry
lies in depends on that address. The CLOS chapters had already met this
rule, that nothing a rebuild leaves behind may be ordered by address
(chapter 78). These caches are memos, so the rebuild empties all three when
it finishes, and they fill again the first time they are used.

The same step changed the slot functions' fast path of chapter 115. That
chapter's first shortcut let `slot-value` ask the slot protocol nothing
while no program's method of it existed anywhere. The stores library of
chapter 116 has such a method, and it is part of every world, so by the
time this step made its thousands of `definition` instances the shortcut
never ran in a built world. Since this step the slot functions compare an
instance's wrapper with that of the last instance found plain before they
ask anything. Chapter 115 tells that change, and what it cost.

## What did it cost?

In Rust, the native second reading in `build_image` and the two-byte packed
strings. In Lisp, `%record-system-definitions`, the
lazy `definition-form`, the positions in the rebuild's reading loop, and
the two fixes above. Every world carries 2 MB more, which a browser
downloads once and keeps. A build takes about as long as before.

## What is still missing

The browser can show the system's source but cannot yet change the system
from it: `load` of a system file and the warm rebuild need the host to
supply files, and the browser host has none. #151 left that open. A system
definition records no references, so `who-calls` knows only what a person's
definitions call.
