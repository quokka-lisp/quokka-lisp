# Commits, rolling back and save points

> *Where this fits.* In Quokka an edit is installed the moment you press
> Cmd-Enter (chapter 131), and every definition replaced is kept as a
> version of the new one (chapter 84). Systems (chapter 136) group a
> program's packages under one name. What was missing was a way back: a
> state you were happy with, given a name, to return to after an
> experiment went wrong. This chapter adds commits, which name the state
> of one system's definitions, rolling back to one, and save points, which
> keep the whole world, data included. It also adds a viewer that shows
> both.

*Status: done, step E of phase 7 (#328).*

## Something to come back to

Suppose you have the Tower of Hanoi working and decide to shade the
disks. Three definitions later the drawing is broken and you no longer
remember what `draw-disk` said before. The world has kept every version of
it, but versions are kept one definition at a time, and the state you want
back is three definitions at once, as they were at a moment you never
marked.

A commit marks that moment. We follow Smalltalk's order: the world runs
what you installed, and a commit only names it. Git's order is the
reverse. There an edit is a draft until it is committed, and the program
that runs is the committed one. We chose Smalltalk's order when the
environment was designed (*The environment, on paper*), because under
Git's every experiment needs a commit before it can run.

What one commit covers was the first question of this step. A commit
could take the whole world, with one number for everything, or one
system. We chose one system. That is how Monticello, Pharo's version
control, keeps a version for each package. It also fits what a commit will
do later, when it writes a system's changed packages to the system's home
on a file host (*The environment, on paper*, *Packages, systems and
files*). A commit of the whole world would mix the Tower of Hanoi with the
Rolodex, and writing files would have to split it again. The cost is that
a definition in no system, such as scratch work in `CL-USER`, cannot be
committed until it is put in one.

## What a commit keeps

A commit is an object in the world, kept on its system:

```lisp
(defclass commit ()
  ((system :initarg :system :reader commit-system-name)
   (number :initarg :number :reader commit-number)
   (message :initarg :message :reader commit-message)
   ;; A universal time.
   (time :initarg :time :reader commit-time)
   ;; Every definition the system's packages had, in their packages'
   ;; order: the objects themselves, which stay as they were, since a
   ;; definition is replaced by a new one and never changed.
   (definitions :initarg :definitions :reader commit-definitions)))
```

The last slot is why commits cost so little. A definition object is never
changed. Installing a new `draw-disk` makes a new definition and keeps the
old one as its version (chapter 84). So a commit does not copy any text. It
keeps a list of the definition objects that were current, and the
collector keeps them alive for as long as the commit is.

The number counts up per system, so the Tower of Hanoi's commits are 1, 2,
3 whatever the Rolodex does. Making one is a function call:

```lisp
(quokka-ui:commit-system "hanoi" "Shaded disks")
```

Before it commits, `commit-system` compares the system's definitions now
with the last commit's, and refuses if nothing changed, as Git refuses an
empty commit. A commit that marks nothing new only makes the history
longer to read. The comparison is `system-changes`, which answers each
difference with a status, `:new`, `:changed` or `:removed`. Two
definitions count as the same if they are one object, or were made from the
same text:

```lisp
(defun %same-definition-p (a b)
  (or (eq a b)
      (and (equal (definition-text a) (definition-text b))
           (or (definition-text a)
               (equal (definition-form a) (definition-form b))))))
```

The second test is there because evaluating the same form again makes a
new object: a file loaded twice, or a rollback putting a definition back.
Without it, rolling back would leave every definition it put back marked
as changed.

## Changed since the last commit

A commit is only useful if you can see what has changed since it. The
browser now draws an asterisk, in the theme's warning colour, after each definition that differs from
the last commit, and after each system with any such definition, with a
legend under the column. The start page says it for each world: "3
definitions changed since the last commit". The page cannot read the
world's heap, so the world tells it. After each event the world counts its
uncommitted definitions and, when the number changes, sends the message
`(:uncommitted n)`. The page keeps the number with the world's other
details and writes it at the next checkpoint. Counting compares every
system's definitions, so `%note-uncommitted` does it again only when the
number of definitions, the commits or the systems have changed since the
last time, and otherwise keeps its answer.

## Rolling back

Rolling back to a commit puts each definition back as the commit has it.
What happens to a definition made after the commit was the second
question. One answer leaves it installed and marks it "not in this
commit", for you to remove. We chose the other: the system becomes what
the commit recorded, and later definitions are removed. That is what
Monticello does when you load an older version, and it is the only answer
under which "as it was at commit 1" is true. Nothing is lost, since a
removed definition is kept as a version, and the command asks first, saying
what it will do:

> Roll shop back to commit 1, "First version"? Put back as the commit has
> it: price. Removed, made since: tax. Your data stays as it is, and every
> definition replaced is kept as a version.

The plan has three lists. Definitions the commit has and the world has
changed or lost are put back. Definitions made since are removed. A third
list holds definitions made since that rolling back keeps:

```lisp
(defun %roll-back-plan (system commit)
  (let ((committed (commit-definitions commit))
        (restore nil) (remove nil) (keep nil))
    (dolist (old committed)
      (let ((current (gethash (definition-key old) %definitions)))
        ;; Put back too when another kind of definition has taken its name
        ;; since the commit, a command where the commit has a function.
        (unless (and current (%same-definition-p old current)
                     (or (not (%superseded-p (definition-kind old) (definition-name old)))
                         (%committed-function old committed)))
          (push old restore))))
    (dolist (definition (%system-definitions-now system))
      (unless (%committed-definition (definition-key definition) committed)
        (if (and (%removable-kind-p (definition-kind definition))
                 (not (eq (definition-kind definition) :variable)))
            (push definition remove)
            (push definition keep))))
    (values (%function-last (nreverse restore) committed) remove (nreverse keep))))
```

A name can have changed its kind. If `price` was a function at the commit
and you made it a command since (`define-command`), the world has both
definitions, the function's record unchanged, but only one function called
`price`, which is the command's. `%superseded-p` asks whether a later
definition has taken the name over, and then the function is put back too.
Removing the command afterwards leaves the function alone, because it is the
newer of the two by then. Before we checked this, the rollback found the
record unchanged, did nothing with it, removed the command, and left
`price` with no function at all.

A commit made after the change holds both records, and then the command is
right. `%committed-function` finds the later of the two in the commit, and
that one is put back last.

A variable is always kept. It holds data, and rolling back leaves data
alone, which is the whole difference between a commit and a save point.
Removing `*orders*` would throw away the orders in it. So would a
constant, a type or a structure, which Common Lisp gives no way to
undefine (`remove-definition`, chapter 133, refuses them for the same
reason). The rollback says what it kept and why.

A definition is put back by loading its text again, as a file is loaded,
in its package and with the standard syntax:

```lisp
(defun %restore-definition (definition)
  (let* ((package (definition-package definition))
         (name (definition-name definition))
         (variable (and (eq (definition-kind definition) :variable)
                        (symbolp name) (boundp name)))
         (value (and variable (symbol-value name))))
    (let ((*package* package)
          (*readtable* (copy-readtable %standard-readtable))
          (*read-base* 10))
      (if (definition-text definition)
          (load (make-string-input-stream (definition-text definition)))
          (eval (definition-form definition))))
    (when variable (setf (symbol-value name) value))))
```

We considered putting the old function object back in its place directly,
which is quicker. Loading the text is slower but makes an ordinary
definition, with its text, its version and its macros expanded as they
expand now, by the same path every other definition takes.

The last line is there because of data. A variable whose definition
changed since the commit, say a `defparameter` given a new initial value,
is put back by loading its old text, and loading a `defparameter` sets the
variable, as loading its file would. Our first version stopped there, and
the review of this step pointed out that the rollback's question had just
promised "Your data stays as it is". So the value the variable had is put
back after its definition is: the definition is the commit's, the value is
yours.

Before any of this, `roll-back-system` checks that every definition it will
put back still has its package. A definition whose package was deleted has
nowhere to go, and finding that out half way would leave the system half
rolled back, so the rollback is refused before it changes anything.

Removals go newest first, so that a method goes before the class it is
on. Then the system's definitions take the commit's order again, the order
in which *Open as Text* writes them (chapter 133).

## Through the listener

The *Commit* and *Roll Back* commands do not call these functions
directly. Each runs its call as a new listener entry, with a note under it
saying which command made it:

```lisp
(quokka-ui:roll-back-system "shop" 1)
```

A command that installs definitions works the same way (chapter 131), and
for the same reason. Since #219 every listener entry is journalled with
what the host answered and replayed when the world reopens. So a commit
made a second before the tab died is made again when the world comes back,
and so is a rollback. After the next checkpoint, the commits are in the
snapshot, since they are objects in the heap. A commit needed no storage
of its own.

## Save points

A commit brings back definitions and leaves data alone. Sometimes you want
the opposite. You are about to run a migration on your Rolodex's cards and
want to be able to undo it. That is a **save point**: a snapshot of the
whole world, data and all, kept under a name until you remove it. The
third question of the step was whether to build these now or list only the
two automatic snapshots the page already keeps (chapter 117). Those two are
overwritten at every checkpoint, which makes them a poor way back. So we
built named ones.

A world cannot keep its own snapshot, since a snapshot is the world's heap
written somewhere outside it. It also cannot replace itself while it runs.
So the world asks and the page does the work, through three display
messages: `(:save-point name)`, `(:restore-save-point id)` and
`(:forget-save-point id)`. The page answers with an event,
`(:save-points :kept t :points (...))`, which lists each save point's id,
name and time. It sends one when the world starts and another after each
change, and the world keeps the list to draw. A world kept nowhere, such as
one in a test, is told `:kept nil`, and *Save Point* says it does not apply.

The page keeps a save point the way it keeps a checkpoint (chapter 117).
It waits until the world is idle, saves the heap, loads the snapshot back
and verifies it, then writes it to the world's directory as
`savepoint-<id>.qi` and adds the id to the world's `meta.json`. The image
is written before the list names it, so a tab that dies in between leaves
an image that nothing names, never a name with no image.

Restoring takes more care. The world becomes its save point: the snapshot
is replaced and the journals are emptied, since every entry in them was
written after the save point and must not be replayed onto it. That is
several writes, and a tab can die between any two of them. If it died with
the journals half emptied, the world would reopen with some of its recent
entries and not others. If the snapshot were switched first, it would
reopen with the save point's heap and replay journals written after it.

The answer is a **redo record**, as a database uses. The first write puts
`restoring: id` in `meta.json`, which one write makes true or false. Every
step after it is safe to do twice, and `finishRestore` does them all:

```js
export async function finishRestore(world) {
  const id = world.meta.restoring;
  if (!id) return;
  const bytes = await readBytes(world.dir, `savepoint-${id}.qi`);
  await dropJournals(world);
  const next = world.meta.current === "a" ? "b" : "a";
  await write(world.dir, `snapshot-${next}.qi`, bytes);
  const { restoring, ...meta } = world.meta;
  world.meta = { ...meta, current: next, size: bytes.length };
  await write(world.dir, "meta.json", JSON.stringify(world.meta));
}
```

The page calls it straight after writing the record, and `readWorld` calls
it before opening any world. If the save point's image is gone, removed by
hand or by the browser, nothing has been done yet, so `finishRestore`
drops the record and the world opens as it was, instead of refusing to
open for ever. A restore cut short by a dead tab is finished
the next time the world opens. The storage test in
`scripts/storage-test.mjs` makes the restore fail at each of its writes in
turn and reopens the world after each failure. The world always comes back
either as it was before the restore or as the save point, never as a
mixture.

## The history viewer

*History* opens a viewer on the system you are looking at. From the
browser that is the chosen system. From a definition editor it is the
system of the definition's package. From anywhere else the viewer first
lists the systems to choose from. The viewer has three parts:

1. What changed since the last commit, one line a definition with its
   status and kind, and a *Commit* button that asks for the message on the
   command line.
2. The commits, newest first, each with its number, message, time and
   number of definitions. A commit is a presentation, so a right click
   offers *Roll Back*.
3. The save points, with a *Save Point* button. Each offers *Restore Save
   Point* and *Forget Save Point*.

The two kinds of going back are drawn differently on purpose. A save point
has a teal diamond in front of its name, and its question says what it
throws away: "Everything done since, definitions and data, is gone, unless
a save point keeps it." One button that did both kinds of undo would undo
work you did not mean to undo.

Times are written in Greenwich time, with "UTC" after them. The host does
not tell a world which time zone it is in (chapter 108), so the world
cannot write local time. Writing a time without its zone would mislead.

## What did it cost?

No Rust. In Lisp, `history.lisp`, a slot on the system, an event class
and a line in the command loop. In the page, three functions in
`worlds.js`, the host's answers in `index.html`, and four cases in the
renderer.

Trying it in the browser found three bugs that the native tests could not
see:

1. The renderer's model received the new messages but handed them to a
   `host` function that only its view had, so a save point asked for
   silently went nowhere. The model now passes them on to the view.
2. The commands that run a form in the listener passed no function to call
   when it finished, and the listener called it anyway. The result was the
   error "The function NIL is undefined", printed under the command line
   after the form had worked.
3. After a restore the page reloaded its own address. A world opened from
   the start page has `?worlds` in that address, so the reload showed the
   start page instead of the restored world. The page now opens its plain
   address, which opens the world it opened last.

Each is now covered: the tests that run a commit and a save point through
the renderer's model check that no error is printed.

The review of the step, which read the code without running it, found a
fourth problem that no test had reached. A checkpoint (chapter 117) runs
while the world is idle and can take seconds, since the snapshot is loaded
back and verified in a worker. A restore asked for during one would wait
for the world to be idle, which it was, and start writing while the
checkpoint was still going. The checkpoint, finishing, could then write
the old heap over the restored snapshot and switch the world back, undoing
the restore without a word. A save point's `meta.json` could be lost the
same way. Now the page keeps the running checkpoint's promise, waits for
it before a save point is made, forgotten or restored, and starts no
checkpoint while one of those runs. A restore that fails tells you so and
opens the world again, either as it was, with every journal entry written,
or, if the redo record was written, finishing the restore.

The tests `a_system_is_committed_and_rolled_back` and
`save_points_are_asked_of_the_page`, in the browser crate's unit tests,
type the commands as a person would: they check the browser's marks, the
history's text, the rollback's question and its result, a commit that
survives a reload, and the messages a save point sends.

## What is still missing?

Old commits and save points are never pruned. The design asks that
pruning say what it gives up ("you will not be able to roll back past
commit 40") and that a save point is removed only when asked, and neither
is built. A commit does not yet write its system's packages to a home,
since there is no file host for a browser world to write to. Commits cannot be grouped by task, as Smalltalk's
change sets are. A save point is kept only by the browser page. The native
`quokka` program has no storage of its own to keep one in, and there *Save
Point* says it does not apply. The commits and save points in the history
viewer can be reached only with the pointer, as the gap between tiles can
(chapter 137).
