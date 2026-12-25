# The debugger in a tile

> *Where this fits.* Chapter 89 built a debugger you talk to at a prompt,
> and chapter 98 gave it a place in the listener. This chapter gives it a
> tile, where you see the calls that were going on, look at their
> variables, open the function that failed, mend it and run it again. You
> will also see how a misspelt name gets the right one offered, and why a
> window onto the debugger was much less work than a second debugger.

*Status: done, step H of phase 7 (#331).*

## Mending a function with the mouse

Here are two functions and a list with a mistake in it:

```text
CL-USER> (defun total (l) (+ 0 (reduce #'+ l)))
CL-USER> (defun average (l) (list :avg (/ (total l) (length l))))
CL-USER> (list (average (list 1 2 "3")))

debugger invoked on a TYPE-ERROR in thread "listener form 3":
The value "3" is not of type NUMBER
...
0: (REDUCE #<function +> (1 2 "3"))
0]
```

You could always go on from here by typing: `up`, `list-locals`, `source`, a
new `defun`, `restart-frame`. That takes knowing the commands, and the
function has to be typed again from memory.

Under the message there is now a button, *Debug*. It opens a tile beside
the listener with the error at the top, the restarts as buttons, and the
calls below them, innermost first:

```text
The value "3" is not of type NUMBER
In listener form 3. The form waits in the listener.

Ways to go on
[0: Return to the listener.]
[1: Terminate this thread.]

Calls, innermost first
  0: (REDUCE #<function +> (1 2 "3"))
▸ 1: (TOTAL (1 2 "3"))
      L = (1 2 "3")
      [Edit] [Retry]
  2: (AVERAGE (1 2 "3"))
```

A click on a call, or the arrow keys, shows that call's variables under it.
A click on a value opens it in the inspector. *Edit* opens the function's
text in the definition editor of chapter 131, and Cmd-Enter installs what
you changed while the form still waits. *Retry* makes the call again with
the function as it is now, and if that was the mistake, the form finishes
in the listener and the tile closes.

## When should it open?

The design had said that an error opens the debugger's viewer, which is
what SLIME, the Lisp environment for Emacs, does: its debugger appears
for every error. In a tiled screen every tile that opens takes its
room from another, so a mistyped name would move everything you were
looking at, and closing the tile would move it back. Most errors at a
listener are that kind of slip, over as soon as the message is read.

Smalltalk has a second arrangement. An error shows a small notice with a
few buttons, and one of them opens the full debugger. We took that one. The
notice was there already, since the debugger has always said its piece in
the transcript, and it needed only the button. A click on a line of the
restarts in the transcript now takes that restart too, so for a slip you
need neither the tile nor the keyboard.

A third way was to unfold the calls inside the listener's entry and open
nothing. It is the least to build, but a long list of calls pushes the
transcript off the screen, and you cannot keep it in view next to the
function you are mending.

## One debugger, seen twice

A form at the listener runs in a thread of its own, and when it fails, the
debugger runs in that thread, on top of the calls that failed. The tile is
drawn by the command loop, which is another thread. So the tile cannot
simply be the debugger, and we had to decide what goes between them.

For reading, the debugger now keeps what it is looking at in one object:

```lisp
(defstruct (debug-session (:constructor %make-debug-session)
                          (:copier nil))
  condition restarts reports frames (frame 0) (chosen nil) level package thread
  (offers nil))
```

These had been four special variables. A special variable's binding belongs
to the thread that made it (chapter 105), so the command loop could not
have seen them. The listener is handed the object along with the
debugger's prompt, and the tile draws from it. That is safe without a
lock, because while the prompt waits for a line the stopped thread does
nothing at all.

For acting, the obvious design was a function that the command loop asks the
stopped thread to call: invoke this restart, retry this frame. We nearly
built it, and then asked what happens on a reload. The world reopens by
running each listener form again and giving it the answers it was given the
first time, among them the lines typed at the debugger's prompt (chapter
117). A restart taken through some other door would not be among those
answers. The form would come back to the prompt, find no line, and be
marked as not run again.

So everything the tile does is typed at the prompt. *Retry* enters
`restart-frame` there, and a restart's button enters its number, through the
one function that Enter calls as well:

```lisp
(defun %enter-at-debugger (listener text &optional then)
  (let* ((stream (%listener-stream listener))
         (editor (%listener-reading-editor stream)))
    (setf (%listener-when-prompted stream) then
          (%entered-elsewhere stream) (not (eq %focused-viewer listener))
          (%prompt-draft stream) (if (%blank-p (editor-text editor))
                                     nil
                                     (editor-text editor)))
    (set-editor-text editor text)
    (%enter-line listener editor)))
```

The transcript then shows what was done, and you can learn the typed
commands by watching the buttons use them. The journal needed no change
and replay needed none. What was half typed at the prompt when you pressed
a button is put back at the next prompt, and the focus stays in the tile
you are working in, unless the restart you took asks for a value, which has
to be typed in the listener.

One thing did not fit. The prompt has a current frame, on which `return` and
`up` work, and the tile has a chosen one. If you choose the call of `total`
in the tile and type `return 6` in the listener, you mean that call.
Entering `frame 1` at every click would fill the transcript with clicks, so
a choice waits, and goes in ahead of the next line you enter.

The restarts in the transcript brought a fault that a review found. A line
you can click on holds the object it stands for, and a restart is a closure
(chapter 10): it holds the variables of the code that offered it. The transcript is
never emptied, so every form that ever failed would have stayed in the
world, and in every snapshot, with all its data. When a form ends, its
restart lines now keep their text and let the restarts go.

## Installing while a form waits

An editor could not install anything while a form was running, because an
install is a listener entry (chapter 131), and a form in the debugger is
still running. So the one moment at which you most want to install a
definition was one at which you could not.

Queueing the install as an entry after the failed form would have put the
two in the wrong order. On a reload, the form would run first and *Retry*
would call the broken function, which is mended only by the entry after
it. The repair is part of what happened to the form, and it has to be
among the form's own lines. (There is one way to lose it there: a form that
you end with *Stop* is not run again on a reload. What was installed at its
debugger is then written to the journal as entries of their own.)

The text cannot be typed at the prompt as it stands, though. It has to be
read in the package of its definition, which may not be the debugger's, and
it can hold several forms. The debugger got a command for it, `install`,
which takes a package and a number of lines:

```text
0] install "COMMON-LISP-USER" 2
   (defun total (l)   ; strings count as nothing
     (reduce #'+ (remove-if-not #'numberp l)))
TOTAL
0] restart-frame
((:AVG 1))
```

The lines are all taken from the prompt before anything in them is read. If
one of the forms fails, the debugger that opens inside this one finds none
of them left over, waiting to be mistaken for commands.

While testing this we found that a definition typed at the debugger had
never kept its text. The world keeps every definition's source with its
comments (chapter 84), but the debugger read a form and passed it on without
the characters it came from, so the function you had repaired came back
from the browser with its comments gone. The debugger now reads through a
stream that remembers what it has read.

## Use ADD-RECORD instead

The first mock-up of the environment, drawn before any of it existed, had a
beginner type `add-recrod` for `add-record`, and a debugger that offered the
name they meant. SBCL has no such restart. Quokka now does:

```text
CL-USER> (add-recrod 2)

debugger invoked on an UNDEFINED-FUNCTION in thread "listener form 2":
The function COMMON-LISP-USER::ADD-RECROD is undefined.
...
restarts (invokable by number or by name):
  0:             Use ADD-RECORD instead.
  1: [CONTINUE ] Retry calling COMMON-LISP-USER::ADD-RECROD.
  2: [USE-VALUE] Call specified function.
```

It needed the ordinary restarts first. SBCL lets you go on from an undefined
function by defining it and trying again, or by naming another function, and
from a variable without a value by giving it one. Quokka had none of these.
When the machine meets a name with no value, it calls a Lisp function that
signals the error (chapter 81), and we had assumed that the function never
returns. It turned out that it can. The machine was about to push the
variable's value, or the function, onto its stack, and whatever the Lisp
function returns is pushed there. So a restart that supplies a value has only to
return it, and this is the whole of the restarts for a function:

```lisp
(defun %signal-undefined-function (condition name)
  (prog ()
   again
     (return
       (restart-case (error condition)
         (continue ()
           :report (lambda (stream) (format stream "Retry calling ~A." (%name-with-prefix name)))
           (if (%fboundp name) (symbol-function name) (go again)))
         (use-value (function)
           :report (lambda (stream) (write-string "Call specified function." stream))
           :interactive %prompt-for-form
           (if (functionp function) function (fdefinition function)))))))
```

There is one exception. In `(funcall 'add-recrod 2)` the machine is
already making the call when it finds that the name has no function, and a
returned value would be taken for the call's result. The machine says so
when it reports the error, and such a call gets no restarts of this kind.

What is a near name? We count the slips of the fingers that turn one
spelling into the other: a letter left out, one too many, one mistyped,
or two neighbours swapped. This is the *optimal string alignment distance*,
a variant of the better known **Levenshtein distance**, which does not have
the swap and counts it as two. A swap is the commonest slip there is, and
`add-recrod` is one. Two slips are allowed, one in a name shorter than seven
characters, and none in a name shorter than four, since `cat` and `car` are
different words. A name spelt exactly right that lives in a package you
are not using is offered as well, as `quokka-ui:open-viewer`.

The search looks at every name the package can see, about a thousand of
them, and takes 60 milliseconds. We put it in the debugger, not where the
error is signalled: a program that expects the error and handles it does not
wait for suggestions that nobody will read.

## What did it cost?

The machine changed by one flag, the one for `funcall`. The debugger's four
variables became an object, the listener's stream grew eight slots, and the
tile is one new library file, `debugger-viewer.lisp`. The world is 2%
larger, and drawing a hundred rows of buttons takes 0.5% more steps, since
there are more commands to look through for the ones that apply.

A warm rebuild, in which the world compiles itself again, went past its
step budget in this step, and chapter 41 tells how we mistook that for a
loop.

The tests in `crates/quokka-wasm` press the buttons:
`the_debugger_tile_mends_and_retries` does what the first section
describes, then reopens the world from its journal and asks for the mended
function and its comment.

## What is still missing?

A call in tail position replaces its caller's frame (chapter 10), so a
function whose last act was the failing call is not in the list. If `total`
had ended in the call of `reduce`, the list would go from `reduce` straight
to `average`.
SBCL has the same gap at its usual settings.

*Edit* does not apply to a function with no text, such as a `lambda` or one
that a macro of your own made, and it shows the whole function, without
marking the place in it that failed. A form typed at the prompt still
cannot use the frame's variables by name (chapter 89). And taking the
suggestion finishes the form without correcting it: the mock-up changed the
misspelt text in the listener as well, and here `add-recrod` stays in the
transcript as you typed it.
