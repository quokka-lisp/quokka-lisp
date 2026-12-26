# What a page remembers

> *Where this fits.* Chapter 140 gave a program away as one HTML file, and
> whoever opened it found an empty Rolodex every morning. This chapter lets
> the page keep what they type into it, and lets the next version of the
> program find it there. The stores of chapter 116 already write every change
> to a journal, so it looked as if the work was done. You will see why a
> journal is the wrong thing to keep when the program that reads it is not
> the program that wrote it.

*Status: done, step F3 of phase 7 (#344).*

## Your sister's address book

You export the Rolodex and send `rolodex.html` to your sister. She puts forty
cards into it. A week later you mend the search and send her the file again.
She opens the new one, and she expects two things: that the search works, and
that her forty cards are there.

The environment you work in could give her the second. It keeps the whole
world in the browser, a snapshot and journals (chapter 117), and opens it as
it was. But a snapshot holds the program as well as the data. If her page
kept its world, she would open your new file and get last week's world out of
the browser, with her cards and the old search in it. She would have to
choose between them.

So a page keeps data and no program. The data is what is in the program's
journalled stores, since putting an object there is how a program says that
it matters. A variable that holds the text in the search field is not kept,
and is empty again in the morning, which is what most programs want.

We considered a third way, a *Save* button that downloads the page again
with everything in it, as a word processor saves a document. It works in every
browser. It also depends on her pressing it, and the new version still would
not know the old one's cards.

## The journal is the wrong thing to keep

A journalled store writes an entry for each transaction (chapter 116), and
these are entries it might write:

```text
(:transaction 2 (:set 7 rolodex::email "ada@example.org"))
(:undo 2)
```

The first says: in store 2, set the slot `email` of object 7. The second:
undo the last change of store 2. To a world that starts from the same
snapshot as the one that wrote them, that is exact, and nothing could be
shorter. Your new version is another world. If you added a store for
telephone calls above the one for cards, store 2 is now the calls. An
undo needs the change before it, and the change before that.

What stays true from one version to the next is a statement about an object
and not about a change: this card is called Ada and has this address. So at
the end of a transaction the world gives the page each object the
transaction touched, as it is now. We call that a row:

```text
("ROLODEX::*CARDS*" 1000001
 "(ROLODEX::CARD (ROLODEX::NAME \"Ada Lovelace\") (ROLODEX::EMAIL \"ada@example.org\") …)")
```

The page puts it in the browser's database under the store and the number,
in place of the row that was there. An undo is nothing special, since it also
leaves an object in some state, and that state is the row. Nothing has to be
replayed in order, and there is no log that grows. Databases write such rows
to their own logs and call them *after-images*. The function that decides
what the page is given goes through what the transaction did, and asks for the
rows of every object in it:

```lisp
(defun %keep-changes (store log)
  (when %keeping
    (let ((key (car (rassoc store %store-keys :test #'eq)))
          (numbers (make-hash-table))
          (rows nil))
      (flet ((note (number object)
               (when (and number (not (gethash number numbers)))
                 (setf (gethash number numbers) t)
                 (setq rows (append (%changed-rows store key number object) rows)))))
        (if (null key)
            (%say-not-all-kept)
            (dolist (entry log)
              (when (member (car entry) '(:add :remove)) (note (third entry) (second entry)))
              (note (gethash (second entry) (store-numbers store)) (second entry)))))
      ...
```

It is slower than the journal if a card has a hundred slots and one was
changed, because all hundred are written. Cards have six.

## A card that was removed

The page is given a row even for an object that is no longer in the store, an
empty one. Our first version deleted the row, which seemed the obvious thing
to do, and it lost data.

Say John's card is number 1,000,001 and Ada's, made after it, 1,000,002.
Give John's card a slot `friend` that holds Ada's card, and remove Ada. John
was not touched, so his row still says that his friend is card number
1,000,002. When the page is opened again there is no such card. Our reader
took that for a row it could not read, and left John out, and everyone who
referred to John. If your sister then added Bob, Bob got the free number
1,000,002, and at the next start John was back, with Bob for a friend.

We had a test for a reference to a removed card, and it passed. It changed
the other card's name after the removal, so that its row was written again
without the reference. A reviewer who asked what happens if nobody touches
that card found the mistake.

So a removed object leaves an empty row, which holds nothing of what was in
it and says two things: the number is taken, and whoever refers to it refers
to something that was removed. Databases that keep copies in several places
do the same and call the mark a *tombstone*. John's friend is nil after the
next start, and a list of cards has one card fewer.

A second reviewer took a card out of the store and put it back in the same
transaction, which is how a program moves it to the end of the list, and had
two of them after the next start. The card had left number 1,000,001 and
come to 1,000,002, and we had written one row for one object. The two numbers
are two places, and both had changed. So the function goes through the
numbers now. If the card that left a place has another one, the empty row says
which, and John finds Ada where she went. The garbage collector leaves the
same kind of note when it moves an object (chapter 6), and calls it a
forwarding pointer.

## Three names

A row is only useful if the next version can tell what it belongs to, and
each part of the answer took a decision.

The application has a name in the browser, since files opened from a disk may
all share one database there. We first planned to make up a random
identifier when a page is exported. It would have been unique, and it would
have lived in your world only: rebuild the program from its files on another
computer, and the next page would have a new identifier and no cards. An
identifier that has to outlive a world must be written in the program. It is
the system's name, or, if you want one that nobody else has chosen, a clause
of the `define-system`:

```text
(:application-id "org.example.rolodex")
```

A store is known by the name it was given in `make-store`, or by the variable
that holds it. A program that renames `*cards*` to `*contacts*` has therefore
lost sight of the cards, although they are still in the browser, and giving
the store its old name brings them back. The stores are looked for when the
page is opened. One that the program makes later, as it runs, would not be
there at the next start to be given its objects, so it is not kept, and the
page says so when something is put in it.

An object is known by its number in the store, and here we nearly mixed up
two people. Quokka Hop keeps the player's settings in a store, and its own
file puts the settings object there when it loads. That object is number 1.
A later version may put a second object there, number 2. But the player may
have made an object too, and that one would also be number 2. So the
two get different ranges. Whatever the program's files make is numbered from
1, and the first object made in the page is number 1,000,001.

The ranges paid for something else as well. A low number tells us that the
object came with the program, so it needs a row only if the user changed it.
A player who never opened the options has no row for the settings, and gets
the new version's defaults. A player who did keeps their own.

Numbers that mean something must not move. An export writes a store's
contents as a list, and a new world numbers a list from 1, so if you deleted
the second of three levels, the third became the second. A player's changes
to level three would have turned up on another level. The export now writes
the numbers when there is a gap in them.

## When the program has changed

The page hands all rows to the world before the first view is made. Most of
the work of reading them was already done, because replaying a journal has to
make objects from text that it does not trust (chapter 116). A slot that the
class has gained since gets its initial value.

A slot that the class does not have is not thrown away. Your sister may open
last week's file by mistake, which knows nothing of the telephone numbers
that this week's put on the cards, and correct a name in it. The old program
cannot show the number, but it keeps what it did not understand next to the
card and writes it back with the row.

A class may also be gone, because you renamed it. Its rows cannot be read,
and neither can a card that refers to one of its objects. We could have shown
the card with the reference left out. But then your sister edits the card,
the card's row is written again, without the reference, and what was only
unreadable is now lost. So an object is read whole or not at all. Its row stays
in the browser, and nothing is written over it. (If it is one of the program's
own objects, that object is there as the files made it, and a change to it is
not kept.) The page has a line at the top:

```text
This version cannot show 2 things saved by another version. Nothing was deleted.
```

She tells you, you send her a version that knows the old class, and all of it
is there again.

Which rows can be read is found by trying. First every object is made, empty,
because two cards may refer to each other. Then each row whose references do
not lead to an object is dropped together with its object, which may
leave another row with a reference to nothing, so the search is repeated
until a round drops none:

```lisp
      (do ((bad (remove-if #'%kept-fits-p kept) (remove-if #'%kept-fits-p kept)))
          ((null bad))
        (dolist (one bad) (%drop-kept one) (push one failed))
        (setq kept (%without-kept bad kept)))
```

## Two tabs

She opens the page twice, by accident, and adds a card in each tab. Both
worlds started with the same forty cards, both give the new one the next
number, and the second row replaces the first. One card is gone, and nobody
saw an error.

Browsers have locks for this, but only on some pages, and we wanted
something that works wherever the database does. A page that opens the
database writes a word of its own into it, a random one. Each write looks
first whether that word is still there, in the same database transaction. If
the word is another's, a page was opened since, and this one writes nothing:

```js
      if (await asked(writing.objectStore("writer").get("token")) !== token) return false;
```

The tab opened last is the one that keeps. The other one says that it no
longer does, and that reloading it will make it the last. Such a word is
called a *fencing token*, and distributed systems use it for the same
purpose: a writer that has been replaced may not know it, so the storage has
to be the one that refuses.

## A way out

Before this step, *Restart* always worked. The page went back to the world in
the file, and whatever had gone wrong was gone too. Now the data comes back,
and if your program fails on something in it, it fails at every start.

So a program that stops and has data offers a third button, *Open without
the saved data*. The page then neither reads nor writes what is kept, a line
at the top says so, and from there the data can be deleted, or opened again
with a better version.

The page speaks up only when it has to. If the browser gives it no database,
it says that nothing will be kept, and only for a program that has a
journalled store: the Tower of Hanoi has none, and its page says nothing. A
write that fails is announced as well, its rows wait, and the next change
writes them too. And if the reading itself is cut short, by a full memory, the
program is not allowed to go on. Half of its cards would be there and empty,
and the first change to one would be written over the row it had not been
given yet.

## What did it cost?

The machine did not change. The page already had a way to give the world the
entries of a journal by its name, and to collect what the world wrote, so
the rows travel as a journal called `kept`. The new code is one Lisp file,
`kept-data.lisp`, and one script, `kept.js`, which chapter 140's bundler
puts into every exported page.

It does make the page's program differ from the one you tried in your own
world in one respect. The undo history of a store is not kept, so *Undo* has
nothing to undo when the page has just been opened. In the environment a
reload brings the history back.

`scripts/kept-test.mjs` plays four versions of a small program against each
other: a store more, a slot less, a class gone and back again. It does so in
Node, with a table for a database. Whether a page opened from a disk has a
database at all is something only a browser can say, and
`scripts/smoke-export.mjs` asks Chrome, with a reload, a newer version, a
second tab and a program that fails on its data.

## What is still missing?

We have tried this in Chrome only. Other browsers have the same database,
but they differ in what they allow a file opened from a disk, and some clear
what a site has stored when nobody has visited it for a while. A person who
puts real work into a page cannot yet take it out again as a file.

If you changed one of the program's objects in the new version, say the text
of level three, and the player had changed level three as well, the player's
level is kept as a whole. There is no merge of the two, as chapter 143 has for
definitions. And the program's objects are known by the order in which its
files make them, so a new level has to be made after the old ones, and an
old one cannot be left out.
