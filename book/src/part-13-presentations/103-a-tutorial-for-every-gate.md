# A tutorial for every gate

> *Where this fits.* Chapters 101 and 102 told what the review after
> phase 4 found in the code: what cost too much, and what went wrong when
> something failed. This chapter tells what it found in the plan. The
> tutorials written as the system's target had never been run, and some of
> what they needed was in no phase. We made each tutorial the gate of a
> phase, and the roadmap went from seven phases to nine. The chapter also
> tells where a warning goes, and the rule about the check that the review
> left behind. Every chapter after this one is built to one of those
> gates.

*Status: decided and built on 28 Nov 2026, from the review after phase 4
(#144): the roadmap is #156, the speed targets #169, the warnings and their
stream #110. Phases 5 and 6 have met their gates since, in chapters 121
and 129.*

## Gates nobody could test

Each phase of the roadmap in `docs/design.md` ends at a *gate*, one thing
that can be shown working, which is how we know a phase is done. Until
this review there were seven phases, and the gates of the first five were
easy to test: `(fact 20)` runs; an image saves and resumes; the compiler
reproduces itself; a function is fixed inside its error; a form is edited
and evaluated in the browser. Each is a test in the repository now. The
last two were not like that. *Click a result to inspect it* and *daily
work happens inside the system* name a feeling more than a fact, and there
was no test we could write for either.

By then we had also written three tutorials, in `docs/tutorials/`: the
Tower of Hanoi, a Rolodex of cards, and a small platform game, Quokka Hop.
Each is a program a person should be able to type into the environment and
watch run, written first so that we would know what writing such a program
ought to feel like. Nothing ran them. The review took each tutorial and
checked it against the system name by name. Most of what they used
existed and behaved as the tutorials said. The system was far too slow for
them, as chapter 101 told. And several things they stood on were in no
phase at all: `loop`, keeping a world in the browser, waiting that does
not spin, and the events of the pointer and of the screen's frames.

Nobody had to decide that `loop` belonged to a phase, because nothing a phase was measured by ever used
it, and so it went two phases unnoticed in a plan that was otherwise
careful.

## Each tutorial a gate

We made each tutorial the gate of a phase (#156). Phase 5 ends when the
Tower of Hanoi runs as written, phase 6 when the Rolodex does and survives
a reload, and phase 7 when Quokka Hop runs at sixty frames a second. Phase
8, the environment proper, kept the gate of daily work inside the system,
which by then would have the three tutorials under it. That made nine
phases, numbered 0 to 8, where there had been seven.

When phase 6 was done we swapped the last two (#323, 4 Dec 2026). Typing
programs of more than a few forms into the listener showed that it is the
wrong place to write them, and Quokka Hop would have been written there
too. So the environment is phase 7, with an editor and a browser of
definitions, and games are phase 8, with Quokka Hop still their gate. The
environment's gate became a tutorial gate as well: the Tower of Hanoi and
the Rolodex run as written, in full, with the systems, history, commits
and export that their own gates left out.

A tutorial becomes a test through the renderer's model. The page's
renderer (chapter 97) turns the world's messages into a page, and its
model of the page runs in Node as well as in a browser and can write the
screen out as text. So a script can type a tutorial's code into the
listener form by form, as a person would, and compare what the screen
says with what the tutorial says it should. Chapter 121 tells how that was
built for the Tower of Hanoi, chapter 129 for the Rolodex, and chapter 142
how both came to be followed in full from the tutorials' own text.

We considered keeping the seven phases and adding steps inside them for
what was missing. That would have filled the gaps we knew of and left the
gates as abstract as before, and the tutorials still untested, which is how
the gaps went unnoticed in the first place. The cost of what we chose is
that every phase now carries what its tutorial needs, whatever part of the
system that is. Phase 5, the first, took `loop`, waiting that parks,
keeping a world in the browser and the pointer's events, beside the
presentations and commands it was planned for, and it became the largest
phase by far.

Two choices came with the new phase 5. Three of the review's findings
changed what an image holds: processes that park while they wait (#147),
a value cell for each process that binds a special variable (#175), and
packed arrays of bytes and doubles (#153). Each change of what an image
holds makes the images saved before it unreadable, so we made all three at
once, at the start of phase 5, before anyone kept a world in the browser
(chapters 104 to 106). And in six of the review's decisions we chose more
than it recommended, each time the standard or the fuller way now rather
than a smaller step to be replaced later: the whole journal in place of a
snapshot alone (chapter 117), the tile frames drawn by Lisp at once
(chapter 112), the source text of the system's own definitions kept in the
image (chapter 118), AMOP's slot protocol (chapter 115), keeping the fresh
record in redisplay (chapter 111), and SBCL's value cells (chapter 105).
The review had recommended the smaller step in each of them.

## Targets for speed

The review's measurements also became targets (#169), set the same day so
that phase 5 would be built against them: a generic function call in 100
steps, `make-instance` in 500, a key at the Tower of Hanoi in 4
milliseconds of the world's time, and a form at the listener in 30. The
step benchmark of chapter 101 holds the system to what it has reached:
it began with 34 common forms and the steps each cost, and a run fails if
any costs more. Chapters 114 and 120 tell the rounds that followed. Not
every target has been reached; the listener's has, and a generic call
stands at about 130 steps.

## Where a warning goes

When the compiler finishes a unit, a line at the terminal, a file given to
`load` or an entry at the listener, it warns of every function and
variable the unit used and nobody has defined (#110). Chapter 85 tells how
it knows. The question here is where the warning goes.

Common Lisp has a stream for it, `*error-output*`, and until this review
it was the same stream as `*standard-output*`: both wrote to the console.
So a warning was text in the middle of the program's output, and nothing
reading the output could tell the two apart. The tests could not, either,
and a differential test that compares Quokka's output with SBCL's needs
to, since SBCL writes its warnings elsewhere and its output would not have
them (chapter 12). `*error-output*` is now a stream of its own,
`%error-console`, whose writes are a host request of their own,
`%write-error-console`. The terminal sends them to standard error, the
browser's listener binds `*error-output*` to its own stream while a form
runs, so that a form's warnings appear under it, and the test harness
keeps them in a list of their own, which is why a differential test file has an `ERRORS`
section apart from its output.

What the warning says is SBCL's, a `style-warning` for a function, which
may be defined later in the same file, and a plain `warning` for a
variable, which is more likely a mistake. Warnings for unused variables, a
wrong number of arguments and a redefinition are not built.

## The check that was read

On the day the review's fixes went in, one of them went in with a failing
test. The change made a record send only the text it had gained, the
`:append-text` of chapter 101, and a test of the record stream still
expected the whole text. The check was run, and its log was read, and the
failure in the middle of a long log was missed; the commit after it put
`main` right. A log is read by a person, who can miss a line, and an exit
status is read by the shell, which cannot. So the project's notes now say that a
commit goes in only on the check's exit status, written as an `if` around
the check, never on a log that was read.

The same review made the check run more: the page's smoke tests, which
it had left out, and the script that checks that every file of the
compiler is one the build reads, both now run in `scripts/check.sh`
(#197). We then decided, before
phase 5 went on, that every finding of the review would be finished first,
not carried, and the order of phase 5 in `docs/design.md` starts with
them.

## What did it cost?

The code was small: a host request for the error stream, its answer in
each host, and the error console stream in Lisp. The plan grew by two
phases, and turning the tutorials into tests took more of phases 5 and 6
than anything else in them: the Tower of Hanoi's gate, which chapter 121
tells, found what the tutorial said and the system did not do, and so did
the Rolodex's, in chapter 129.
