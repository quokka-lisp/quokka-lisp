# Waiting that parks

> *Where this fits.* Chapters 90 and 91 gave a world several processes
> taking turns on one machine, with threads, mutexes and wait queues on
> top, and chapter 92 added channels. All of them wait the same way: a loop
> that tests and yields. This chapter replaces that loop with a process
> that leaves the scheduler until someone wakes it, finds deadlocks on the
> way, and gives programs `sleep` and timeouts without giving the machine a
> clock. Phase 5's tutorials start processes that wait, and the browser's
> world can now rest while they do.

*Status: done, issue #147, step B of phase 5, with chapters 105 and 106.*

## What waiting by yielding cost

Chapter 91 said that a waiting thread costs a few steps each time the
scheduler comes round to it. The review after phase 4 (chapters 101 to
103) measured it, and it
was 150 to 650 steps, because each turn runs the test again, and the test
for a mutex is a compare-and-swap inside a closure called from a loop.
Those steps are charged to whatever form is running, so a form that fitted
its step budget alone could fail because other threads were waiting:

| Twenty runs of `(dotimes (i 20000) nil)` | Time |
| --- | --- |
| no other thread | 0.47 s |
| 10 threads blocked in `receive` | 0.71 s |
| 100 threads blocked in `receive` | 4.99 s |
| 100 threads blocked on a mutex | 15.8 s, and the loop ran out of budget |

Two other faults came with it. In the browser a world is *idle* when no
process can run, and the page stops running slices until the person does
something (chapter 94). A thread waiting by yielding can always run, so a
world with one in it never rested, and the page worked at full speed for as
long as the thread lived. And when every thread was waiting for another, so
that none would ever go on, the machine could not tell: it spun until the
budget ran out at the terminal, and for ever in the page.

## Parking

An operating system does not let a sleeping process test its own condition
over and over. It takes the process off the list of those that can run, and
puts it back when another process does whatever it was waiting for. Quokka
already did this for one kind of waiting: a process that asks the host for
something is **parked** while the others run, and the host's answer makes
it runnable again (chapter 90). We gave processes the same thing for
waiting on each other.

A process waits in three steps. It says what it waits for, as any Lisp
object: the mutex, a channel's waiter, the thread whose end it wants. It
tests whether that has happened. And if not, it parks, and the scheduler
passes it over from then on. Whoever makes the thing happen calls
`%process-wake` on the same object, which gives every process waiting for
it a **wake-up**; the woken process runs again, and goes back to the test.
All of it is one function in `threads.lisp`:

```lisp
(defun %park-until (test on deadline)
  (%process-wait on)
  (unwind-protect
       (do () ((funcall test) t)
         (let ((woken (%with-interrupts
                        (if deadline (%process-park deadline) (%process-park)))))
           (cond ((eq woken :deadlock)
                  (error 'thread-deadlock :thread (current-thread)))
                 ;; The host's timer: the time is up. One last look.
                 ((stringp woken) (return (funcall test))))))
    (%process-stop-waiting)))
```

The order of the first two steps matters. Suppose a thread tests a mutex,
finds it held, and before it can park the slice ends and the owner runs and
lets the mutex go. The owner wakes the mutex's waiters, but the thread has
not parked yet, so there is nobody to wake; then the thread parks, and
waits for a wake-up that has already come and gone. This is the *lost
wake-up*, the classic fault of condition variables. The answer we use is
the one Java's `LockSupport.park` uses. Waiting begins before the test, and
a wake-up that arrives while the process is still running is kept, in the
process's `WAKE` slot, until it next parks; that park then returns at once,
and the loop tests again. Java calls the kept wake-up a *permit*. Nothing
in the scheme needs a lock around the test.

`release-mutex` wakes the mutex, `condition-notify` wakes the token of the
waiter it chose, a channel's partner wakes the waiter it completed, and the
machine wakes a process object when the process ends, which is what
`join-thread` waits for. A wake reaches every waiter on the object, not
one. Waking one is cheaper, and SBCL's mutexes do it with a futex, but if
the one we woke were terminated before it took the mutex it would take the
wake-up with it, and the rest would wait for ever. With a broadcast each
waiter tests again and all but one park again, which costs a few steps
when the mutex is let go and nothing at all while it is held.

## A waiter that leaves

A wait on a queue with a time limit, or one ended by `terminate-thread`,
leaves without being told, and its token must not then take a notification
meant for a thread still waiting. Our first version had the leaving waiter
take its token out of the queue with `remove`. It did that after letting
the mutex go, so nothing stopped a notifier, or a waiter arriving, from
changing the queue at the same moment. `remove` takes many steps, a slice
could end in the middle of it, and the list it wrote back was the queue as
it had been before the other change. The review after phase 5 (#252) wrote
a program that SBCL runs correctly every time: three consumers waiting for
items, six pollers that wait with a short time limit and pass on any
notification they get, and a producer that notifies once for each of 300
items. Quokka consumed all 300 in about half of the runs. In the rest,
tokens of waiters that had left came back into the queue and took later
notifications, or a poller whose token had just been set answered that its
time was up, and the consumers fell asleep with items still in the list.

Our tests had never seen it, because the test host has no clock. A timer
goes off only once nothing else can run, so a time limit never ran out
while a notifier was busy. The test for #252 gives its host a clock that
moves on a millisecond each time it is asked, and with the old code its
consumers stall.

The review suggested that the leaving waiter take the mutex again before it
removes its token. That closes the race, but a thread ended while it waits
for the mutex would leave its token behind, so we took another route, in
which a leaving waiter never touches the queue. A token is a vector of one
slot that holds nil while its waiter waits, and a single
**compare-and-swap** decides what happens to it. A notifier changes it from
nil to t, and a waiter leaving untold changes it from nil to `:gone`.
Exactly one of them can succeed:

```lisp
(unwind-protect
     (%wait-until (lambda () (eq (svref token 0) t)) :on token :timeout timeout)
  (%compare-and-swap-svref token 0 nil :gone))
```

A notifier that finds a token gone passes over it to the next, so its
notification is not spent on nobody. A waiter whose time ran out just after
it was told finds its token t and answers t, so the notification it took is
not lost either. The gone tokens are dropped from the queue by the next
waiter to arrive, which holds the mutex, as everything that changes the
queue does.

## Deadlocks for nothing

When the running process parks and no other process can run, there are two
possibilities. Someone is waiting on the host, for a line or a timer, and
the host's answer will start things moving again; the machine stops the
slice and lets the host answer. Or nobody is, and then every process is
waiting for another and none will ever be woken. That is a **deadlock**,
and the scheduler has found it without looking for it. The machine gives
the main process the wake-up `:deadlock`, and its wait signals a
`thread-deadlock`, the name SBCL uses for the condition it signals when
threads wait for each other's mutexes in a cycle:

```
quokka> (quokka-thread:receive (quokka-thread:make-channel))
; Deadlock: every thread is waiting for another, and none can go on.
```

This finds every deadlock that involves the main process, and none among
background threads while the main process waits for the next event in the
environment. Those threads are stuck, but an event may yet lead the
program to wake one of them, so the machine cannot know.

## Time from the host

A wait with a time limit needs to know what time it is, and the machine has
no clock. Chapter 90 left timeouts out for that reason, and `:timeout` on a
mutex or a wait queue was refused with a message saying so. We asked again
whether the machine should have one, and decided that it never will, for
three reasons. The core builds for `wasm32-unknown-unknown`, which has no
clock to read (rule 2). The same image run for the same number of steps
must give the same result, which the fixpoint, every step count in the
benchmark and the invisibility of slices rest on; a machine that read the
time would make all of them depend on how fast the computer was. And a
world saved in the middle of a computation and loaded next week must not
hold a time that was true last week.

So time is something a world asks the host, like the text of a file. Two
new requests carry it. `%current-time` is answered with the milliseconds
since 1970, from the computer's clock at the terminal and `Date.now()` in
the page. And a park can take a deadline in those milliseconds, which turns
it into a `%TIMER` request: the process waits on the host, and the host
answers once the time has come. A host answers a timer only when it is due,
and when every process is waiting and the first that can go on is asleep,
the terminal's host sleeps until then (`Host::sleep_until`). The page sets a
JavaScript timeout for the time `Quokka::next_timer` names and stays idle
until it fires. A wake-up that comes before the deadline withdraws the
timer, so a waiter with a timeout is woken like any other.

On these two requests are CL's `sleep`, and a working `:timeout` on
`join-thread`, `grab-mutex` and `condition-wait`, which answer as SBCL's do
when the time runs out. A host with no clock, such as the tests', answers
the time as zero and lets a timer go off as soon as nothing else can run,
which keeps the tests fast and their results the same every time.

## What it bought

The same loop, with a hundred threads parked on a mutex, now takes 0.42
seconds against 0.39 alone, where it took 15.8 and failed. The page's world
goes idle with a thread waiting in it, and `(sleep 0.5)` in a world with
nothing else to do leaves the computer alone for half a second.
`waiting_parks_in_the_scheduler` in `differential.rs` holds the hundred
threads, both kinds of deadlock and every timeout to these answers, and two
tests in the browser host's own check the idle world and a sleeping line.

## What did it cost?

In Rust, three slots in a process, five primitives, two kinds of host
request and a scheduler that steps over a parked process and finds a
deadlock in the same place. In Lisp, `%wait-until` is now two short
functions and every wait names what it waits on. The process object grew,
which is one of the three changes of image format phase 5 makes together
before anyone keeps a world; the other two are chapters 105 and 106.
