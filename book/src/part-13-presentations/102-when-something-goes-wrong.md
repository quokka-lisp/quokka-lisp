# When something goes wrong

> *Where this fits.* Chapter 101 told what the review after phase 4 found
> about cost. This chapter is about the second thing it found: the
> processes of Part XI arrived without their cleanup paths, and several
> mistakes a person makes in the first hour could leave a world that no
> longer answered. It tells how a computation that is given up still runs
> its cleanups, how two threads intern one name, what repairs a world whose
> `*package*` is not a package, and the limits on the debugger and the
> budget. Chapter 103 tells the rest of the review: warnings, and the
> roadmap.

*Status: done on 28 Nov 2026, from the review after phase 4 (#144): its
findings #159, #160, #170 to #173, #176, #177 and #179 to #183. What
happens when Stop is pressed was changed again after phase 6, and chapter
94 tells it as it is now.*

## Three shapes of weakness

The review sorted what it found into three shapes. The first was cost, and
chapter 101 told it. The second, what the tutorials needed that no phase
held, changed the roadmap, and chapter 103 tells it. The third was that
concurrency had arrived without its cleanup paths. Part XI built threads,
mutexes and channels, and tested each of them doing what it should. Few of
the tests asked what happened when a thread was stopped in the middle of
one, or when two threads did the same thing at once, or when a person did
something the system did not expect.

The answers were mostly bad, and they had one thing in common: the world
did not crash, it stopped answering. A lock stayed held for ever, so that
every later use of a channel waited. A loop printed the same failure 176
times. The terminal spun at full speed and read nothing more. Quokka's world
is meant to be kept for months (chapter 7), and one that has stopped
answering has to be started again, losing whatever it held that was not
saved.

## Giving up a computation

The step budget stops a form that runs too long (chapter 2). When a form
used up its budget, the machine gave it up by dropping its stack where it
stood: the special variables it had bound were put back, since the machine
keeps a list of those, and nothing else was. So an `unwind-protect`
cleanup, the code that Common Lisp promises to run however a form is left
(chapter 14), did not run. The review ran a loop of `try-send` and
`try-receive` on a channel until the budget stopped it. The channel's
functions take a mutex, release it in a cleanup, and the budget had
stopped the loop while it held the mutex. Every channel operation in the
world after that failed with the mutex *already held*, for the life of the
world (#173).

We considered having the host reset the library's mutexes after giving a
form up. That would have put knowledge of the library into the host, which
should know nothing about it, and it would have fixed mutexes and no other
cleanup. What we built instead treats the end of the budget the way
`terminate-thread` treats a thread (chapter 91): the main process is told
to end, and at its next safe step it unwinds to its base, running every
cleanup on the way, and halts.

```rust
pub fn begin_winding_down(heap: &mut crate::heap::Heap) -> bool {
    heap.mutate(|mc| {
        let Some(main) = crate::process::main(mc) else {
            return false;
        };
        crate::process::focus_main(mc);
        mc.set_slot(main, crate::process::TERMINATE, Value::T);
        // Parked, it would never run to end (#147).
        crate::process::give_wake_up(mc, main, Value::T);
        mc.set_main_only(true);
        true
    })
}
```

It gets a million more steps for this, `WIND_DOWN`, and only a computation
that uses those up as well, a cleanup that loops for ever, is dropped the
old way. A form that ends inside its budget never sees any of it.

The *safe step* needed a second look. A process told to end must not end
while it is already running a cleanup, or the cleanup itself would be cut
off half done; so the machine puts the end off while the process is inside
one. It found out by looking at the innermost record on the process's
stack, and a cleanup that bound a special variable, or set up a handler,
pushed a record of its own on top of the one that marked the cleanup, so
the end was not put off (#176). Now
`Vm::cleanup_in_progress` walks every record down to the base. SBCL takes
the other view and lets a cleanup be interrupted; we preferred the rule a
person can rely on, that a cleanup which has started finishes.

Running the wind-down under GC torture, which collects and checks the heap
at every step (chapter 4), found one more fault on the way: after an
unwind past a record, the frame pointer could be left above the stack
pointer, pointing at nothing, until the next step put it right. An unwind
now clears the frame pointer when it drops the frame, and the project's
notes keep the rule.

Stop in the browser was the same fault with a button on it. It too dropped
the computation, and a thread that a form had started went on running
after Stop with no way left to end it (#195). Chapter 94 tells how Stop
now asks the main process to end, ends every other process too, and what
the review after phase 5 changed in it.

## A full heap

The heap has a limit, and a program that keeps allocating reaches it.
Quokka halted the computation when it did, which in the browser counted as
a failure, and three failures in a row stopped the program. Common Lisp
has a condition for running out, `storage-condition`, and since this
review the machine signals it, in a reserve of an eighth more heap that it
grants itself once, so that the handler has room to run (#159). Chapter 20
tells it, with why `storage-condition` is not an `error`.

The same finding asked how long a collection takes, which nothing had
measured, because a pause the person can feel is the reason a collector
becomes *generational* (chapter 6). `Heap::live_words` counts the words a
collection kept, and the page asks for it and for the number of
collections, and warns in its console when one takes more than 16
milliseconds, a frame of the screen at sixty a second. The first reading
was 4.7 milliseconds for 316,326 live words in the browser. Lisp is never
told, since a program that could see when the collector runs could behave
differently because of it, which rule 4 forbids.

## Two threads intern one name

Reading `foo` twice must give the same symbol twice. That is what
*interning* means (chapter 8): the reader looks the name up in a package,
and makes a symbol only if there is none. Three threads that each interned
the same sixty new names, switched every few steps, got eighteen pairs of
different symbols with one name between them (#179). Each thread looked,
found nothing, and made its own, because another thread could run between
the looking and the making. SBCL gave none.

So making a symbol now happens under a lock, `%intern-lock`, and the look
that finds nothing is made again once the lock is held. A look that finds
the symbol, which is nearly every look, takes no lock at all, so reading is
no slower.

```lisp
(defun %intern-new (string package)
  (let ((me (%current-process)))
    (%without-interrupts
      (do ()
          ((let ((owner (%compare-and-swap-svref %intern-lock 0 nil me)))
             (or (null owner) (eq owner me))))
        (%process-yield))
      (unwind-protect
           (multiple-value-bind (symbol status) (find-symbol string package)
```

Two details of it were learned from the review's other findings. The lock
is taken with a **compare-and-swap** (chapter 91), which no process switch
can split. And a process that already holds the lock may take it again:
the budget can give up a form while it holds the lock, and the wind-down's
cleanups may intern a name. `%without-interrupts` around it does not stop
other threads from running; it only puts off this thread's *end*. What must not be interleaved needs a lock, and the project's
notes now say so in those words.

A nested `with-mutex` on a mutex the thread already held was the same kind
of fault from the other side (#183). The inner form released the mutex as
it left, and the outer form went on as if it still held it. The inner one
now remembers whether it took the mutex, and releases only what it took,
and the library has `with-recursive-lock`, as bordeaux-threads has, for a
program that means to take a lock twice.

## A world whose syntax is broken

`(setq *package* 5)` is a mistake a person can make in a minute, and it
made a world that no longer read anything (#181). The reader interns every
symbol it reads in `*package*`, so every line after it failed, the line
that would have mended it included; with the debugger on, the debugger's
banner failed while it printed and opened another debugger, 176 deep.
`(setq *readtable* nil)` spun the terminal at full speed, since a read that
failed gave up nothing it had read and was tried again on the same input
(#180).

SBCL checks these variables before its listener reads, and puts back a
value that cannot work, saying so. Quokka does the same now, before each
read of the host loop and as the debugger opens:

```lisp
(defun %repair-syntax ()
  (unless (packagep *package*)
    (setq *package* (find-package "COMMON-LISP-USER")))
  (unless (readtablep *readtable*)
    (setq *readtable* (copy-readtable nil)))
  (unless (and (integerp *print-base*) (<= 2 *print-base* 36))
    (setq *print-base* 10))
  (unless (and (integerp *read-base*) (<= 2 *read-base* 36))
    (setq *read-base* 10))
  nil)
```

A reader error now leaves the line it could not read behind, and the abort
restart is in place before the read begins, so a failed read ends in the
prompt again and not in a loop (#182).

## Limits on the debugger and the budget

A recursion 12,000 calls deep that failed, with the debugger on, said only
that it had used up its budget (#177). The debugger had started printing
the backtrace, at about 400 steps a frame, and spent the budget on it. And
the primitive that lists the frames, `%frames`, walked all of them in one
step, about 10 milliseconds at 100,000 frames, which breaks rule 9: a step
must be short, or nothing can stop the machine while it runs. So the
debugger shows at most 500 frames, `%debugger-frame-limit`, and
`(%frames n)` walks only as many as it is asked for.

The terminal gives a form five million steps, which is too small for some
ordinary work: `(fib 26)` runs out, and so does a loop of 400,000 empty
turns (#160). The default stayed, since it is what stops a runaway form at
a terminal, but `quokka --budget N` changes it, 0 means none, and the
message a form gets when it runs out says how to give it more.

Three smaller findings closed holes of the same family. `funcall` and
`apply` hand a call on to the function they are given, which may itself be
`funcall`; a chain of them was a loop the budget could not see inside, and
now one call is handed on at most 64 times (#170). `Heap::verify`, which
checks a heap before anything trusts it, follows every process's records
and frames, not only the running one's (#171). And a process told to end
while it waits for the host keeps its request until the host answers it
with nil, since a process that runs again expects an answer on its stack
(#172).

## What did it cost?

The Rust part was the wind-down and its step allowance, the walk over the records
for a cleanup, the reserve, the count of live words, `(%frames n)`, the
budget flag, and the limit on handing a call on. The Lisp part was the intern lock,
the recursive mutex, `%repair-syntax` and the frame limit. None of it made
anything that worked slower.

Every one of these came with a test that failed first, and most of them
are tests of something going wrong: a form given up at its budget that
runs its cleanups, three threads interning the same names, a world whose
package is set to 5. They test a different thing from what Part XI's
tests tested, which was that the parts worked when used as meant.
