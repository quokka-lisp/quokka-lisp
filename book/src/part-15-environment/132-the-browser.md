# The browser

> *Where this fits.* Chapter 131 gave a definition an editor of its own,
> but you could only reach it from something that already showed the
> definition: the inspector, or Alt-. on its name. A world holds thousands
> of definitions, a person's few among them, and nothing listed them. This
> chapter builds the browser, which lists the world's packages and the
> definitions in each, and it ends with what it cost to draw a list of nine
> hundred rows on a screen that is drawn again after every event.

*Status: done, step B of phase 7 (#325). The column of systems in front
of the packages came with step D (#327, chapter 136); a package opened as
one text is chapter 133 (#334).*

## Three columns

Smalltalk's system browser has four columns: categories of classes, the
classes in the chosen category, the protocols of the chosen class (groups
of methods the programmer named, such as *accessing* or *printing*), and
the methods in the chosen protocol, with the chosen method's source
underneath. Every Smalltalk definition is a method of a class, so the
columns go from the largest grouping to the smallest.

A Lisp package is a flatter thing. It holds functions, macros, classes,
variables and methods side by side, and a method belongs to a generic
function, not to a class. So Quokka's browser has three columns. The
first lists groups of packages: the systems, each a program by its name
(chapter 136), then *other packages*, the person's packages that are in
no system, and last *the system*, `COMMON-LISP` and Quokka's own packages.
The second lists the packages of the chosen group, by name. The third
lists the definitions of the chosen package, with a heading for each kind
over the definitions of that kind. We considered a column for the kinds,
which would follow Smalltalk more closely, and did not build it: it would
cost a click before every definition, and a package seldom has so many of
each kind that a heading does not do the same job.

The kinds come in the order a file of the package would put them in: the
package's own definition, then constants, variables, types, structures,
classes, conditions, macros, generic functions, methods, and last the
functions. Within a kind, a person's definitions come in their package's
order, which is the order they were first made in, chosen by the design
because it is the order a file must keep (a `defmacro` before its first
use), unless a package's text has moved them (chapter 133). The browser
first sorted them by their numbers, which count up as definitions are
made; but a definition changed in an editor is a new definition with the
next number, so it moved to the end of its kind, and chapter 133 gave
each definition a place of its own, which the definitions that replace it
keep. The system's own all have the number 0, since
the warm rebuild records them afresh from the files, so they are ordered
by the place of their file in the library's load order and then by their
place in the file, which is the order they were made in.

Pressing a package lists its definitions; pressing a definition marks its
row and shows it in the inspector, which has its source and an *Edit*
button. The browser's own bar has *Edit* for the marked definition, and
*Add Definition*, which opens an empty definition editor in the chosen
package, and *Open as Text*, which opens the chosen package as one text
(chapter 133). *Browser* in the listener's bar opens the browser with the
listener's package chosen, and its group with it, and so does
`(quokka-env:browse)` from a form.

The browser was built with two columns, before there were systems. The
first listed the packages, the person's own first, by name, and then,
under the heading *the system*, `COMMON-LISP` and Quokka's own packages;
the second was the definitions. When chapter 136 gave programs names, the
packages moved one column to the right, and the two parts of the old list
became two choices in the new first column, beside the systems. Nothing
else about choosing a package changed.

## Which package is a definition in?

Every definition keeps the package its text was read in (chapter 84), and
that was our first answer. It turned out to be the wrong one for the
system: the whole library is read in package `QUOKKA`, so `car`, which is
`COMMON-LISP`'s, would have been listed there. A definition is listed
instead under the home package of the symbol it names, the package that
symbol was first interned in and that a printed prefix names
(`definitions.lisp` and chapter 36):

```lisp
(defun %definition-home (definition)
  (let ((name (definition-name definition)))
    (case (definition-kind definition)
      (:package (find-package name))
      ((:method :presentation-method)
       (let ((home (%name-home (car name)))
             (written (%written-package definition)))
         (if (and home written (plusp (definition-number definition))
                  (or (%system-package-p home) (package-system written)))
             written
             home)))
      (t (or (%name-home name) (definition-package definition))))))
```

A method is listed with its generic function, and `(setf price)` with
`price`. The first version listed every method that way, and so put a
person's `print-object` method for `item` under `COMMON-LISP`, where
`print-object` lives; chapter 133, which writes a package's definitions as
one text, found it missing from the person's package. A person's method on
one of the system's generic functions is now listed in the package its
text was read in, and the system's own methods stay with their generic
functions.

The same goes for a method written in a package that is part of a system,
whoever's its generic function is. It took us two more mistakes to say it so
simply. When we came to export a system (chapter 139), a method for a function
in another of the system's packages has to be written beside the class it is
for, so we made an exception for two packages of one system. That left a
method in `shop` for a function of another program's library. It was listed with the
library, which is in no system of yours, so a commit of `shop` did not have it
and no file did, and nothing said so (chapter 143).

`%written-package` is nearly always the package the text was read in. But you
may try a new version of the method at the prompt while you are in `CL-USER`,
and that should not take it out of `shop`. The world keeps the earlier versions
of a definition, so the function looks through them, and a method that has a
version written in a package of a system stays with that system.

A package's own definition, its `defpackage`, is listed in the package it
defines, as the first row, since it is the first thing you edit in a new
package (`docs/design.md`, *Systems and packages*). For a person's other
definitions the two answers nearly always agree, since you read
`(defun price ...)` in the package `price` is meant to belong to.

## A list of nine hundred rows

The first version drew its columns again after every event, as most
viewers are drawn, and we knew before trying that this would not do. The
command loop draws every viewer on the screen again after every command
(chapter 96), a key at the listener included, and `COMMON-LISP` has nine
hundred definitions. So the browser draws its columns inside one
`updating-output`, the piece of drawing that is put back as it was when
its cache value has not changed (chapter 130), and the cache value names
everything the columns depend on:

```lisp
    (updating-output (stream :unique-id :columns
                             :cache-value (cons (cons (%browser-group viewer) package) (%browser-world))
                             :cache-test #'%same-browser-columns-p)
```

The first part is the chosen group and package. The rest, the world as
the browser sees it, has five parts:

```lisp
(defun %browser-world ()
  (list* %browser-generation %systems-epoch %commits-epoch %definition-count
         (mapcar #'package-name (list-all-packages))))
```

A new definition anywhere makes `%definition-count` larger. The packages
are there by name, since renaming a package changes no count: our first
version counted the packages, and a review of this step found that a
renamed package, or one deleted and made again in the same form, left the
old names on the screen. `%browser-generation` covers the warm rebuild, which
records the system's definitions afresh from the files under the same
count (chapter 41). A rebuild puts a fresh cons in `%browser-generation`,
and the test compares it with `eq`, so the columns are drawn again from the
new definitions. A counter would have done the same job, but a rebuild may
not depend on a number that differs between two rebuilds.
`%systems-epoch` is a fresh cons in the same way, made whenever a system
is defined, since a system that names an existing package changes the
groups without a new definition count or a new package. `%commits-epoch`
is the third fresh cons, made by every commit and every rollback, since a
commit changes which definitions the browser marks as changed (chapter
138) and makes no definition. It came with #328; until then the world had
four parts. While none of
these changes, putting the columns back cost about 13,000 steps, under a
millisecond, after each event. The browser of chapter 136, with a column
more and a button under the columns, costs about 17,000.

Choosing a package was another matter. We added a form to the step
benchmark that chooses `COMMON-LISP` and `QUOKKA-UI` in turn (`tests/steps/`,
chapter 101), and it cost 231 million steps a choice, about ten seconds in a
browser tab. The Lisp profiler (chapter 114) found three things.

Printing the label of each row with `prin1` was a tenth of it. A symbol is
always listed in its home package, where `prin1` writes no prefix, so the
row shows the symbol's name directly. Walking every definition in the world
and sorting the chosen package's was most of the rest of the Lisp work,
since the sort compared file names at every step and `string<` parses its
keyword arguments on each call. Each definition's place in the order is now
worked out once, as an integer, and the sort compares integers; and what
the browser works out is kept while the world, in the same parts, is
the same, since a person goes back and forth between packages.

The largest cost was neither. It was reconciliation, the step after a
viewer is drawn in which the new records are matched with the ones the page
already has, so that only the differences are sent (chapter 111). The
matching is linear when a redisplay draws what it drew before, because
each new row finds its old row at the first place it looks. A different
package draws nine hundred rows of which none was there before, and each
new row searched all the old ones and found nothing: nine hundred times
two hundred comparisons, and then every old row removed one by one. The
fix was one key. The definitions column is made with a key naming its
package, and a record with a key matches only a record with the same key,
so the old column is taken away whole and the new one put in its place:

```lisp
            (definitions (make-instance 'block-record
                                        :key (list :definitions package)
                                        :properties (list :style (make-text-style :fixed nil nil)))))
```

Together these brought a choice down to about 15.5 million steps on
average, `COMMON-LISP` and the smaller `QUOKKA-UI` in turn. A person's own
packages, with tens of definitions, take a small fraction of that.

Marking the chosen definition had the same problem in a smaller form: if
the mark were part of what the columns are drawn from, a click on a
definition would draw the whole column again. So the chosen definition is
not in the cache value. A click changes the ink of the two rows concerned,
the one that was marked and the one that is now, in the records that are
already on the page; `(setf record-property)` tells the page each change.
When the columns are next drawn, for another reason, they draw the mark
from the browser's state, and the two agree. Pressing the package already
chosen keeps the chosen definition: the columns are put back as they were,
with its row still marked.

## What did it cost?

Four commands joined the list every viewer's commands are chosen from, and
the step benchmark's rows that look through it for each row cost 0.8% more.
Choosing the system's largest packages is still slow, about a second in a
browser tab for `COMMON-LISP`, because drawing nine hundred presentations
is nine hundred times the work of drawing one. A list that draws only the
rows that are on the screen, as long lists in browsers usually do, would
remove that cost, and would belong to the platform, for every viewer.

## What is still missing

The browser finds a definition by its package and kind, not by searching for part of
its name. It lists what a package defines, not the live objects a
definition holds, such as the cards in `*cards*`, which the design's last
column shows. A package opened as one text, to change several
definitions at once, is the next chapter.
