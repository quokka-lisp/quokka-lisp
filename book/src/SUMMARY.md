# Summary

[Introduction](introduction.md)
[What has to be built](what-has-to-be-built.md)
[The thing that builds itself](the-bootstrap.md)

# Part I · The Substrate

- [One word for everything](part-1-substrate/01-one-word-for-everything.md)
- [Why the interpreter cannot call itself](part-1-substrate/02-why-the-interpreter-cannot-call-itself.md)
- [What is alive?](part-1-substrate/03-what-is-alive.md)
- [Rooting](part-1-substrate/04-rooting.md)
- [Objects in the heap](part-1-substrate/05-objects-in-the-heap.md)
- [Cheney's algorithm](part-1-substrate/06-cheneys-algorithm.md)
- [Saving a world](part-1-substrate/07-saving-a-world.md)

# Part II · Reading and Running

- [Text becomes structure](part-2-reading-and-running/08-text-becomes-structure.md)
- [What a form means](part-2-reading-and-running/09-what-a-form-means.md)
- [Functions and scope](part-2-reading-and-running/10-functions-and-scope.md)
- [The trouble with nil](part-2-reading-and-running/11-the-trouble-with-nil.md)
- [Agreeing with something else](part-2-reading-and-running/12-agreeing-with-something-else.md)
- [The special operators, one by one](part-2-reading-and-running/13-the-special-operators.md)
- [Leaving early](part-2-reading-and-running/14-leaving-early.md)
- [Code that writes code](part-2-reading-and-running/15-code-that-writes-code.md)
- [The prelude](part-2-reading-and-running/16-the-prelude.md)
- [Why macros matter, and what hygiene is](part-2-reading-and-running/17-why-macros-matter.md)
- [What a parameter list can say](part-2-reading-and-running/18-lambda-lists.md)
- [Things with an index](part-2-reading-and-running/19-things-with-an-index.md)
- [Errors you can catch](part-2-reading-and-running/20-errors-you-can-catch.md)
- [Records, and a macro that writes ten functions](part-2-reading-and-running/21-records.md)
- [The names with a percent sign](part-2-reading-and-running/22-the-percent-names.md)
- [More than one answer](part-2-reading-and-running/23-more-than-one-answer.md)

# Part III · The Machine

- [Why compile at all](part-3-compiling/24-why-compile-at-all.md)
- [A machine made of instructions](part-3-compiling/25-a-machine-made-of-instructions.md)
- [Where is the variable?](part-3-compiling/26-where-is-the-variable.md)
- [Leaving early, again](part-3-compiling/27-leaving-early-again.md)

# Part IV · The Compiler

- [A compiler in the language it compiles](part-4-the-compiler/28-a-compiler-in-the-language-it-compiles.md)
- [Compiling a whole file](part-4-the-compiler/29-compiling-a-whole-file.md)

# Part V · The Image

- [Saving the world](part-5-the-image/30-saving-the-world.md)
- [Asking the outside world](part-5-the-image/31-asking-the-outside-world.md)
- [A world made of bytecode](part-5-the-image/32-a-world-made-of-bytecode.md)
- [Two evaluators, one answer](part-5-the-image/33-two-evaluators-one-answer.md)

# Part VI · Self-hosting

- [Standing on its own](part-6-self-hosting/34-standing-on-its-own.md)
- [Variables that follow the call](part-6-self-hosting/35-variables-that-follow-the-call.md)
- [Whose symbol is it?](part-6-self-hosting/36-whose-symbol-is-it.md)
- [Eight characters to a word](part-6-self-hosting/37-eight-characters-to-a-word.md)
- [Reading, in Lisp](part-6-self-hosting/38-reading-in-lisp.md)
- [Printing, in Lisp](part-6-self-hosting/39-printing-in-lisp.md)
- [The loop closes](part-6-self-hosting/40-the-loop-closes.md)
- [The image rebuilds itself](part-6-self-hosting/41-the-image-rebuilds-itself.md)
- [The fixpoint](part-6-self-hosting/42-the-fixpoint.md)
- [Places](part-6-self-hosting/43-places.md)
- [The last three, and what a macro can see](part-6-self-hosting/44-the-last-three.md)
- [Lists, loops and sequences](part-6-self-hosting/45-sequences.md)
- [A little language for output](part-6-self-hosting/46-format.md)
- [Numbers without a ceiling](part-6-self-hosting/47-bignums.md)
- [Numbers with a point](part-6-self-hosting/48-floats.md)
- [Measuring against the standard](part-6-self-hosting/49-ansi-test.md)
- [What the first measurement asked for](part-6-self-hosting/50-first-gaps.md)
- [The rest of a symbol](part-6-self-hosting/51-symbol-cells.md)
- [Printing for another Lisp to read](part-6-self-hosting/52-printing-for-another-lisp.md)
- [Compiling on request](part-6-self-hosting/53-compiling-on-request.md)
- [When two packages disagree](part-6-self-hosting/54-packages-that-disagree.md)
- [Arrays, all of them](part-6-self-hosting/55-arrays.md)
- [The small functions](part-6-self-hosting/56-small-functions.md)
- [Bit fields](part-6-self-hosting/57-bit-fields.md)
- [The reader's last gaps](part-6-self-hosting/58-the-readers-last-gaps.md)
- [Hash tables, finished](part-6-self-hosting/59-hash-tables-finished.md)
- [Labels, limits and a counter](part-6-self-hosting/60-labels-and-limits.md)
- [Structures of their own](part-6-self-hosting/61-structures.md)
- [What the sequence functions skipped](part-6-self-hosting/62-sequence-gaps.md)
- [The right error](part-6-self-hosting/63-the-right-error.md)
- [What a macro is given](part-6-self-hosting/64-what-a-macro-is-given.md)
- [An array that holds nothing](part-6-self-hosting/65-an-array-that-holds-nothing.md)
- [Functions named (setf name)](part-6-self-hosting/66-setf-functions.md)
- [Lists that do not end in nil](part-6-self-hosting/67-list-gaps.md)
- [What the compiler skipped](part-6-self-hosting/68-compiler-gaps.md)
- [The last gaps](part-6-self-hosting/69-the-last-gaps.md)
- [Ratios](part-6-self-hosting/70-ratios.md)
- [Phase 2 ends](part-6-self-hosting/71-phase-two-ends.md)

# Part VII · Objects

- [What is a type?](part-7-objects/72-what-is-a-type.md)
- [Classes](part-7-objects/73-classes.md)
- [Generic functions](part-7-objects/74-generic-functions.md)
- [Printing objects](part-7-objects/75-printing-objects.md)
- [Changing classes](part-7-objects/76-changing-classes.md)
- [Method combination](part-7-objects/77-method-combination.md)
- [Looking inside objects](part-7-objects/78-looking-inside-objects.md)

# Part VIII · Conditions

- [Conditions are objects](part-8-conditions/79-conditions-are-objects.md)
- [Handlers that do not unwind](part-8-conditions/80-handlers-that-do-not-unwind.md)
- [The machine's errors](part-8-conditions/81-the-machines-errors.md)
- [Restarts](part-8-conditions/82-restarts.md)
- [Measuring conditions](part-8-conditions/83-measuring-conditions.md)

# Part IX · Definitions

- [Definitions keep their source](part-9-definitions/84-definitions-keep-their-source.md)
- [Who uses what](part-9-definitions/85-who-uses-what.md)

# Part X · Frames and the debugger

- [Frames keep their calls](part-10-frames/86-frames-keep-their-calls.md)
- [Retrying a frame](part-10-frames/87-retrying-a-frame.md)
- [Reading the console](part-10-frames/88-reading-the-console.md)
- [The debugger](part-10-frames/89-the-debugger.md)

# Part XI · Processes

- [Taking turns](part-11-processes/90-taking-turns.md)
- [Threads](part-11-processes/91-threads.md)
- [Channels](part-11-processes/92-channels.md)
- [Phase 3 ends](part-11-processes/93-phase-three-ends.md)

# Part XII · The display

- [A screen the world does not own](part-12-display/94-a-screen-the-world-does-not-own.md)
- [Streams a program defines](part-12-display/95-streams-a-program-defines.md)
- [Output records](part-12-display/96-output-records.md)
- [The renderer](part-12-display/97-the-renderer.md)
- [The listener](part-12-display/98-the-listener.md)
- [Editing a form in the browser](part-12-display/99-editing-a-form-in-the-browser.md)
- [Drawing](part-12-display/100-drawing.md)

# Part XIII · Presentations, and what they stand on

- [Measured for being right](part-13-presentations/101-measured-for-being-right.md)
- [When something goes wrong](part-13-presentations/102-when-something-goes-wrong.md)
- [A tutorial for every gate](part-13-presentations/103-a-tutorial-for-every-gate.md)
- [Waiting that parks](part-13-presentations/104-waiting-that-parks.md)
- [A value cell for each process](part-13-presentations/105-a-value-cell-for-each-process.md)
- [Bytes and doubles](part-13-presentations/106-bytes-and-doubles.md)
- [LOOP](part-13-presentations/107-loop.md)
- [A beginner's first pages](part-13-presentations/108-a-beginners-first-pages.md)
- [What the tests had not run](part-13-presentations/109-what-the-tests-had-not-run.md)
- [The command loop keeps turning](part-13-presentations/110-the-command-loop-keeps-turning.md)
- [Which record survives](part-13-presentations/111-which-record-survives.md)
- [Objects on the screen](part-13-presentations/112-objects-on-the-screen.md)
- [Colours a program can name](part-13-presentations/113-colours-a-program-can-name.md)
- [Where the time went](part-13-presentations/114-where-the-time-went.md)
- [Slots a metaclass can see](part-13-presentations/115-slots-a-metaclass-can-see.md)
- [A store that remembers](part-13-presentations/116-a-store-that-remembers.md)
- [A world that keeps itself](part-13-presentations/117-a-world-that-keeps-itself.md)
- [The system reads its own source](part-13-presentations/118-the-system-reads-its-own-source.md)
- [Help while you type](part-13-presentations/119-help-while-you-type.md)
- [The second look](part-13-presentations/120-the-second-look.md)
- [The tutorial as a test](part-13-presentations/121-the-tutorial-as-a-test.md)

# Part XIV · Tables, fields and stores

- [Events are objects](part-14-tables/122-events-are-objects.md)
- [Tables](part-14-tables/123-tables.md)
- [Fields](part-14-tables/124-fields.md)
- [Commands that take more](part-14-tables/125-commands-that-take-more.md)
- [Slots](part-14-tables/126-slots.md)
- [Undo](part-14-tables/127-undo.md)
- [Files](part-14-tables/128-files.md)
- [The Rolodex as a test](part-14-tables/129-the-rolodex-as-a-test.md)
- [Drawing only what changed](part-14-tables/130-drawing-only-what-changed.md)

# Part XV · The environment

- [An editor for one definition](part-15-environment/131-an-editor-for-one-definition.md)
- [The browser](part-15-environment/132-the-browser.md)
- [A package as text](part-15-environment/133-a-package-as-text.md)
- [Desktops](part-15-environment/134-desktops.md)
- [Help](part-15-environment/135-help.md)
- [Systems](part-15-environment/136-systems.md)
- [Moving the gap between tiles](part-15-environment/137-moving-the-gap-between-tiles.md)
- [Commits, rolling back and save points](part-15-environment/138-commits-and-save-points.md)
- [A system written as files](part-15-environment/139-a-system-written-as-files.md)
- [An application as a web page](part-15-environment/140-an-application-as-a-web-page.md)
- [The debugger in a tile](part-15-environment/141-the-debugger-in-a-tile.md)
- [Two tutorials, followed to the end](part-15-environment/142-two-tutorials-to-the-end.md)
- [A home on the disk](part-15-environment/143-a-home-on-the-disk.md)
- [What a page remembers](part-15-environment/144-what-a-page-remembers.md)

# Looking ahead

- [The environment, on paper](looking-ahead/the-environment-on-paper.md)

---

[Glossary](glossary.md)
[Further reading](further-reading.md)
[Where the ideas came from](where-the-ideas-came-from.md)
