# A world that keeps itself

> *Where this fits.* Chapter 113 gave stores a journal, kept for the moment
> in a list in the world. This chapter gives the journal a home in the
> host's storage, adds a second journal for definitions, and teaches the
> browser page to keep worlds: reload the tab, and the listener is as it
> was. That is half of phase 5's gate.

*Status: done, the third sub-step of step G of phase 5 (#209).*

## No Save button

Until now, reloading the page threw the world away. The page fetched
`world.qi`, the image the build made, every time, and the only way to keep
work was to download the world and serve the file again. `docs/design.md`
had decided something else: a world has no Save button, and saves itself
as you work, by snapshots of the whole world taken from time to time and,
between them, journals of what changed. The review after phase 4 found
none of it built (#145), and we chose to build all of it in phase 5 rather
than a snapshot alone, because without a journal "no Save button" is a
promise a crash can break.

## Two journals and a sequence number

There are two journals, one for each kind of change. The **definitions
journal** holds every definition the person installs at the listener, as
its text and the package it was read in; replaying it loads that text
again, so each definition comes back with its source. The **data journal**
holds the transactions of journalled stores, chapter 113's commands. A
definition is journalled only when it comes from the listener: a file being
loaded, or the journal being replayed, writes nothing. And only forms that
define something are journalled: replaying any other form, such as a
`store-add` typed at the listener, would do a second time what the data
journal already holds.

Nothing at all is written to either journal while they are replayed. The
entry being replayed is in the journal already, and whatever it does again
is its own effect, which the next replay will make again too. We learned
this from Quokka Hop, whose `(defvar *settings* (store-add ...))` adds to a
store while it is defined: each replay of that `defvar` wrote a new data
entry, numbered as the entry being replayed, and each reload before a
checkpoint added another (#213). That a definition's own store changes are
then made twice is the larger half of the same issue, and the next step of
phase 6 takes it on by journalling every form the listener runs (#219).

Writing to the journal is a request to the host, as reading a file is,
since the journal lives in the host's storage. `%journal` sends the kind and
the entry; `%journal-entries` asks for every entry written since the last
snapshot.

Every entry carries a sequence number from one counter for both journals,
and the counter is kept in the world, so every snapshot holds the number of
the last entry it includes. Replay merges the two journals by that number,
so that a store created by a `defvar` exists before the cards added to it,
and skips every entry whose number the snapshot already has. That rule is
what makes the checkpoint safe.

## The checkpoint

A journal grows, so the page checkpoints. When the world has been idle for
a second and a half and something has changed, the page asks the world for
an image, loads it back into a second machine to check that it is whole,
writes it beside the current snapshot, and makes it the current one by
rewriting a small file that names it. Only then does it drop the journal
entries it had taken before the image was made. If the tab dies before the
switch, the old snapshot and the whole journal are as they were. If it dies
between the switch and the trimming, the journal still holds entries the
new snapshot has, and the sequence numbers tell replay to skip them. A
snapshot of today's world takes a few milliseconds to make and some tens of
milliseconds to check, so the page can afford one whenever the person
pauses.

## Worlds in the browser

The page keeps its worlds in the Origin Private File System, a file system
each site gets of its own, with no prompt and no files the person sees. On
load it opens the world that was open last; with none, it makes the first.
A **Worlds** button opens the start page, which lists the worlds with their
sizes and when each was last opened, and offers New, Upload, Open, Download
and Delete. It also says, honestly, that a change of Quokka's image format
may make an old world impossible to open, until worlds can move to a new
format through their source (#145's decision). The page asks the browser
not to evict its storage under pressure, with `navigator.storage.persist()`.

One small thing went with it. A form after `#` in the address is run in the
listener, which is how the tests drive the page; with worlds kept, a crafted
link could have run a form in someone's own world. Such an address now opens
a new world that is kept nowhere.

## What did it cost?

In Rust, two host requests and the browser host's journals in memory, which
the page reads and writes. In Lisp, `journals.lisp`: the sequence numbers,
the listener's definitions, and replay when the environment starts. In the
page, the storage, the checkpoint and the start page. The test gives a
fresh world the journals another world wrote, as the page does after a
crash, and finds its definitions and its store's cards again.
