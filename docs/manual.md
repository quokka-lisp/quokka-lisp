# The Quokka developer manual

How to build Quokka, run it, rebuild it, test it, and add to it. Every
command here was run before it was written down; if one stops working, the
manual is wrong and should be fixed in the same commit as whatever changed it.

Three documents, three jobs:

| | answers |
| --- | --- |
| **this manual** | *how* do I do X? |
| [`docs/design.md`](design.md) | *what* is Quokka, and what has been decided? |
| [the book](../book/src/SUMMARY.md) | *why* is it built this way? |

Run everything from the **repository's root**. Some commands ask for files by
path relative to it.

---

## 1. Setting up

**Rust**, through `rustup`. `rust-toolchain.toml` pins a stable toolchain and
the two WebAssembly targets, and `rustup` installs them the first time `cargo`
runs here.

> **The `PATH` trap.** `rust-toolchain.toml` is read only by rustup's own
> `cargo`, the one in `~/.cargo/bin`. A Homebrew or distro `cargo` earlier on
> your `PATH` ignores it, has no WebAssembly standard library, and fails with
> a misleading *can't find crate for `core`*. `scripts/check.sh` puts rustup's
> toolchain first itself. For your own commands, either do the same or run:
>
> ```bash
> export PATH="$HOME/.cargo/bin:$PATH"
> ```

**Optional tools.** Nothing below is needed to build Quokka. Each one turns on
a part of the checks, and `check.sh` says which parts it skipped.

| tool | install (macOS) | what it adds |
| --- | --- | --- |
| `sbcl` | `brew install sbcl` | the **oracle**: every differential test is also run on SBCL, a real Common Lisp, and must agree |
| `wasmtime` | `brew install wasmtime` | runs the tests compiled to WebAssembly (`wasm32-wasip1`); without it they are only built |
| `wasm-pack` | `cargo install wasm-pack` | bundles the browser environment and dev console |
| `node` | `brew install node` | with `wasm-pack`, runs the page's bundle and the environment through the renderer's model (`scripts/smoke-wasm.mjs`) |
| `cargo-deny` | `cargo install cargo-deny` | checks the licences and sources of every dependency, as CI does |
| `mdbook` | `cargo install mdbook` | renders the book as a website; the Markdown reads fine without it |

---

## 2. The `quokka` program

Everything is one program, `quokka`, built by the crate of the same name in
`crates/quokka`. Run it through
cargo, with `--release` for anything to do with worlds:

```bash
cargo run --release -p quokka -- ARGUMENTS
```

or build it once with `cargo build --release` and run `target/release/quokka`.

| command | does |
| --- | --- |
| `quokka WORLD.qi` | **run a world**: a REPL in which every form is read, evaluated and printed by the world's own Lisp. This is Quokka |
| `quokka build OUT.qi [SRC...]` | make a world from nothing, the cold build (§3) |
| `quokka build --application OUT.qi` | make the world an application is exported into as a web page: the library without the environment (§2, *In the browser*) |
| `quokka rebuild IN.qi OUT.qi` | have a world rebuild itself from the files on disk (§3) |
| `quokka bootstrap` | the **tier-0 interpreter** that makes the first world. Not Quokka itself: no packages, no Lisp reader, printer or `eval` |
| `quokka bootstrap --compile` / `--show-code` | the same, with each form compiled by the bootstrap compiler; `--show-code` prints the bytecode first |
| `quokka bootstrap --run FILE` | interpret a file and print the differential format (tier-0 baselines, §5) |
| `quokka bootstrap --compile-file FILE` | compile and verify every form of a file, installing none of it |

`quokka` on its own refuses, because Quokka always runs *from* a world, and
says how to make one. `quokka help` prints the table above.

### Where the code is

| crate | holds |
| --- | --- |
| `crates/quokka-vm` | the machine a world runs on: values, heap, collector, bytecode VM, primitives, images, the host protocol. No interpreter: it cannot reach one (#29) |
| `crates/quokka-bootstrap` | what only the cold build needs: the Rust reader, the tree-walking interpreter, `boot::build_image`, and the whole-system tests (`tests/differential.rs`) |
| `crates/quokka` | the `quokka` program |
| `crates/quokka-wasm` | the browser host: the environment page, its renderer, and the dev console |
| `lisp/` | everything above the primitive table: the prelude, the compiler, the tier-1 library |

### Working in a world

```text
$ quokka build world.qi
world.qi: 2410904 bytes, 301313 words, sequence 1

$ quokka world.qi
Quokka 0.0.0 — phase 7 · The environment
world.qi: 317704 words, sequence 1 · compiled · tier 1
:save FILE saves this world · Ctrl-D leaves
quokka> (defun hello () :saved-in-the-world)
HELLO
quokka> (find-package :cl)
#<PACKAGE "COMMON-LISP">
quokka> :save mine.qi
mine.qi: 2414016 bytes, 301702 words, sequence 2
quokka> ^D

$ quokka mine.qi
quokka> (hello)
:SAVED-IN-THE-WORLD
```

- **The banner says what is running**: which world, how many times it has
  been saved (its sequence), compiled, tier 1. The bootstrap interpreter says
  it is the bootstrap and prompts `boot>` instead of `quokka>`, so the two
  can't be confused.
- **`:save FILE`** saves the world as it is between two forms: your
  definitions, your packages, your data. It is a REPL command, handled
  between forms, so a world is never saved halfway through a computation.
  It is the only command: any other line is Lisp, `:a-keyword` included. The
  file is replaced only when the new one is whole on the disk, and only if
  what is there is a world.
- **Every value is printed**, a line each, and `; No values` for a form
  that has none, as at SBCL's REPL. `*`, `**` and `***` hold the last three
  primary values, `/`, `//` and `///` the last three lists of values, `+`,
  `++` and `+++` the last three forms, as in the browser's listener: so
  `(quokka-thread:join-thread *)` joins the thread the last form made.
- **A form may span lines.** The prompt changes to `...` until the world's
  reader has a whole form, so a `defun` can be pasted, and
  `quokka world.qi < file.lisp` runs a file.
- **`(load "path/to/file.lisp")`** loads a file into the world, with the path
  relative to the directory you started in.
- **`(describe x)`** says what an object is: its kind, an instance's or a
  structure's slots, what a symbol names. A program changes how its own
  objects print and are described with methods on `print-object` and
  `describe-object`.
- **An error opens the debugger** when the world's input is a terminal
  (`docs/debugger.md`). It shows the condition, the restarts and the frame
  that signalled, and prompts `0] `. A number invokes a restart; `help`
  lists the commands (`backtrace`, `frame N`, `up`, `down`, `list-locals`,
  `source`, `restart-frame`, `return FORM`, `abort`, ...); anything else is
  evaluated where the error happened. Fix a function by typing its new
  `defun`, then `restart-frame`. For a name that is not defined, the first
  restarts are the nearest names that are, *Use ADD-RECORD instead*. With
  input piped in, the debugger is off
  and an error is reported as before; `(quokka-debug:enable-debugger)` and
  `disable-debugger` switch it. `(read-line)` and `(read)` read from the
  terminal too.
- **Threads** (`docs/processes.md`): `(quokka-thread:make-thread fn :name
  "worker")` runs FN beside everything else, and `join-thread` waits for its
  values; `with-mutex` and wait queues as in SBCL's `sb-thread`; Go-style
  channels (`make-channel`, `send`, `receive`, `select`) and
  `(spawn-task 'f args...)`, whose channel receives F's value. Threads run
  while the world is running something; at the `quokka>` prompt, waiting
  for your next line, they wait too.
- **`(quokka-debug:print-backtrace)`** prints the calls in progress, one a
  line, `0: (FOO 1 2)`, innermost first; inside a `handler-bind` handler it
  shows how the error was reached. `quokka-debug:frames` returns them as
  objects, and `quokka-debug:restart-frame` runs one again, calling the
  current definition of its function, so a function redefined in the handler
  runs fixed (`docs/frames.md`).
- **A file a program opens is kept in the world** (#306), on the *image
  host*: `(with-open-file (s "notes.txt" :direction :output) ...)` writes
  into the world, not to the directory you are in, in the terminal as in
  the browser, and the world's next save keeps it. `open`, `with-open-file`,
  `probe-file`, `delete-file`, `rename-file`, `file-length` and
  `file-position` work on characters; a name is a string, since there are
  no pathnames yet, and `probe-file` and `truename` answer the name.
  `(quokka-env:image-files)` lists the files. `load` reads a file of the
  name on the image host if there is one, and otherwise from the disk. In
  the browser, the listener's **Upload File** copies a file from your
  computer into the world, and **Download File** (typed at the command
  line, which asks for the name) saves one from it.
- **A world reads files under the directory you started it in, and nowhere
  else.** Not through `..`, not by an absolute path, and not through a
  symbolic link that leads out: a name is judged by where it leads. So a
  world someone sent you cannot read your home directory. `--root DIR` gives
  it another directory in place of the current one, and `--allow-read PATH`
  adds a file or a directory; both go before the world's name:
  `quokka --allow-read ~/lisp world.qi`. A file must also be a regular file
  of at most 16 MB.
- **A world writes no files unless you say where** (#330).
  `quokka --allow-write DIR world.qi` lets it write in DIR, and read there:
  only files named `.lisp`, and none in a directory whose name begins with a
  dot, such as `.git`. This is for a system's home, below.
- **A form is given up after 5,000,000 steps**, about a third of a second,
  because nothing can interrupt a form yet and a REPL that hangs is worse.
  `--budget N` gives a form N steps and `--budget 0` as many as it takes:
  `quokka --budget 0 world.qi`. A form that is given up runs its
  `unwind-protect` cleanups first.
- **Warnings go to standard error.** When a line, a loaded file or a
  listener entry names a function or variable that nothing has defined, the
  world warns as the unit ends, usually about a misspelt name (§7). Writes to
  `*error-output*` go there too, so `quokka world.qi < in > out` keeps them
  out of `out`.
- **A saved world keeps working across a rebuild.** `quokka rebuild mine.qi
  new.qi` replaces the system's own functions and leaves yours alone, since
  they are not in the system's source.

### The bootstrap, for working on the interpreter or the compiler

```text
$ quokka bootstrap
Quokka 0.0.0 — bootstrap · the tier-0 interpreter, which makes the first world
Not Quokka itself: no packages, no Lisp reader, printer or eval. To run Quokka, give it a world: quokka WORLD.qi
boot> (+ 1 2)
3
boot> (find-package :cl)
; the function FIND-PACKAGE is undefined          ← tier 0 has no packages
```

`quokka bootstrap --show-code` prints every form you type as bytecode before
running it.

### In the browser

The browser runs a world too (#84), and carries no interpreter: the page
fetches an image and the machine runs it. From the repository root:

```bash
scripts/environment.sh
```

builds a world and the browser bundle, serves them on port 8080, and opens
`http://localhost:8080`; Ctrl-C stops it. `scripts/environment.sh 9000`
serves on another port, and `--no-build` serves what was built last time.
Its server tells the browser not to cache, so a reload after a rebuild gets
the new world. By hand, the script is these four commands:

```bash
cargo run --release -p quokka -- build crates/quokka-wasm/www/world.qi
cargo run --release -p quokka -- build --application crates/quokka-wasm/www/application.qi
wasm-pack build crates/quokka-wasm --target web --out-dir www/pkg
python3 -m http.server -d crates/quokka-wasm/www 8080
```

The page is the **environment** (phase 4,
`docs/display.md`): the listener, where a form typed and entered with
**Enter** is evaluated and its value shown under it. Enter in an unfinished
form makes a new line, indented; **Shift-Enter** makes a plain one. Any earlier form can be
edited and run again with **Cmd-Enter** (or Ctrl-Enter): it runs as a new
entry at the bottom, and the old results are struck through. An error opens
the debugger in the listener, as at a terminal; type a restart's number, or
a debugger command, at its `0]` prompt, or click on a restart. *Debug*, under
the message, opens the **debugger's tile** (#331): the restarts as buttons and
the calls that were going on. A click on a call, or the arrow keys, shows its
variables; a click on a value inspects it; *Edit* opens the call's function
in the definition editor, where Cmd-Enter installs it while the form waits;
*Retry* makes the call again. The tile closes when the form ends.

The listener's editors help while you type (phase 5 step H):
- **Up** on the first line of the form at the bottom brings back the form
  entered before it, and **Down** on its last line goes forward again.
  **Alt-p** and **Alt-n** (Option on a Mac) do the same wherever the caret is.
- **Tab** indents the line the caret is on, as SLIME does; with a selection,
  every line in it (#322). On a line already indented right, with the caret
  past the indentation, Tab completes the name before the caret. It matches
  hyphenated parts too: `m-v-b` finds `multiple-value-bind`. When several
  names match, a list opens: Up and Down choose, Enter or Tab take one,
  Escape closes it. Past 200 matches, the list shows the shortest names
  first and counts the rest.
- A parenthesis with no partner is drawn bold red. The partner of the one
  at the caret is drawn green.
- **Cmd-click** a name (Ctrl-click elsewhere), or press **Alt-.** with the
  caret on it, to open its definition in the inspector.
- **Escape** and then **Tab** leaves the editor, since Tab alone indents and
  completes.

The keyboard reaches everything (#241). **F6** and **Shift-F6** move the
focus to the next and the previous tile (*Next Tile*, *Previous Tile*). Tab
reaches the presentations in a tile, and the **menu key** or **Shift-F10**
opens the menu of the one with the focus, or of the tile.

**Desktops** (#326) keep one task's tiles each. The strip above the tiles
names them: press a desktop's button to show it, or **+** for a new one
with a listener of its own. **F8** and **Shift-F8** show the next and the
previous desktop; type *Close Desktop* on the command line to close the
one shown, after it asks about any unsaved work on it. A program makes a
desktop from a layout template with `(quokka-ui:open-desktop :name "Shop"
:layout 'shop-layout)`, whose slots `open-viewer :slot` then fills, and
renames one with `(setf (quokka-ui:desktop-name desktop) "Shop")`. Every
desktop, with its tiles and zoom, is kept across a reload.

**Help** (#335): press **F1**, the **Help** button at the end of the
command line, or type *help* on it, for a tile listing every command you
can type on the command line, grouped by what it applies to, with its keys
and what it does, and then every key: the keys of commands, the keys an
editor handles while you type, and the page's own. A command you define
with `define-command` is listed as soon as it is defined, with its
documentation string as its description. The keys an editor handles are
written out in `%typing-key-help` (`lisp/library/help.lisp`): a key added
to an editor's key table must be added there too, or
`the_help_names_every_key_an_editor_asks_for` fails.

**Stop** (Cmd-period, or Ctrl-period) abandons a
form that will not end, and **Save world** downloads the world as an image
— serve it as `world.qi` to carry on from it.

**A world in the browser keeps itself** (#209, #219): the page stores
worlds in the browser's Origin Private File System. It takes a checked
snapshot whenever the world has been idle a moment, at the latest half a
minute after its first unsaved change (`checkpoint.js`), and when the tab is
hidden or closed, and between snapshots the world journals every form the
listener finishes, with what the host answered it (the lines it read, the
clock), and each transaction a command makes in a journalled store.
Reloading the tab opens the last snapshot and evaluates those forms again,
so the listener and every variable a form set are as they were. What a
command did outside a journalled store since the last snapshot is lost,
and so is a form still running when the tab closed. If the journals cannot
be written (the browser's storage is full, or the world was deleted from
another tab), the bar says "Not kept since" a time and why, until they are
written whole again; Download keeps a copy meanwhile (#222). A form that is not run
again (Stop ended it, or on replay it asked for something it did not ask
for the first time) comes back marked, and *Run Again* in the listener's
bar runs the marked forms. A presentation the listener shows can be dragged
into an editor, which writes the object there as it prints.
**Worlds** in the bar opens the start page: your worlds with their sizes,
New, Upload, and for each Open, Open without replaying (the last snapshot,
dropping the journals written since: for a world whose replay does not
end), Download and Delete. **Download** saves the
open world as a `.qi` file. A form after `#` in the address always runs in a
new world kept nowhere, never in one of yours.

Each viewer is in a **tile**, whose frame shows its title and its command
bar, ending in *Zoom*, *Split* and *Close* (phase 5, #206). Drag the gap
between two tiles to move the boundary (#337); the sizes are kept. The command
line under the tiles runs a command typed by its title (`step back`, with
any case and spacing), its function's name (`step-back`, or
`hanoi::step-back`), its label, or the start of its title; a name that
could mean several is answered with their titles (#239). A value the
listener shows is a presentation: a right press on it opens a menu of what
can be done with it, *Inspect* among them, which shows it in the inspector
beside the listener (#208). A symbol or a function there has a row for its
definition, which shows the source. *Edit* in the inspector's bar, on the
function, on a symbol that names one definition or on the definition
itself, opens that source in the **definition editor** beside it (#324);
so does `(ed 'name)` at the listener, and *New Definition* in the
listener's bar opens an empty one. **Cmd-Enter** (Ctrl-Enter elsewhere), or
*Install*, runs the text in the listener, read in the definition's package,
and the editor says which version it made; a mistake goes to the debugger
in the listener. The title says *edited* while the text has changes not
installed, and *Close* then asks first; *Revert* puts back the installed
text, a newer one if it was installed from elsewhere meanwhile. A layout
with a slot named `:editor` gets the editor there. *Browser* in the
listener's bar, or `(quokka-env:browse)`, opens the **browser**: your
systems, *other packages* and *the system* in the first column, the
chosen one's packages in the second, and the chosen package's definitions
in the third, under a heading for each kind. Pressing a definition shows it in
the inspector; the browser's *Edit* opens it in an editor, and *Add
Definition* opens an empty editor in the chosen package. *Open as Text*, in
the browser's bar or on a package, opens a person's package as one text,
with a margin naming each definition and its version; *Install*
(Cmd-Enter) runs only what changed in it, removes a definition whose
stretch was taken out (asking first) and keeps the text's order.
A **system** (#327) names a program's packages, the viewer it starts with
and its layout: `(quokka-ui:define-system :shop (:packages :shop)
(:main-view shop-viewer) (:layout shop-layout))`. *New System shop* on the
command line, or *New System* under the browser's columns, makes a
package and a system called `shop` in the listener and opens the package's
definition in an editor. *Start Application shop*, or the command on a
system you press on, opens the main view on a desktop named after the
system, laid out by its layout, and shows that desktop if it is open
already. `(quokka-ui:find-system :shop)`, `systems` and `package-system`
find them from a form. A **commit** (#328) gives a message and a number to
a system's definitions as they are: *History*, in the browser or on the
command line, opens the history of the system you are looking at, listing
what changed since its last commit, its commits and the world's save
points; *Commit Fixed the totals* commits with that message, as
`(quokka-ui:commit-system "shop" "Fixed the totals")` in the listener does.
The browser marks each definition and system changed since the last commit
with an asterisk. *Roll Back* on a commit, or `(quokka-ui:roll-back-system
"shop" 1)`, puts the system's definitions back as the commit has them and
removes those made since, asking first; variables and their data stay. A
**save point** keeps the whole world, data and all, in the page's storage:
*Save Point Before the migration* makes one, and *Restore Save Point* on
one, which asks first, reopens the world as it was then. The start page
says how many definitions have changed since their last commit.
*Export System shop*, or `(quokka-ui:export-system "shop")`, writes the
system as files (#329): one for each package, `system.lisp`, which loads
them, and `values.lisp`. The browser saves them as `shop.zip`, and they
stay on the world's file host under `shop/`; `(load "shop/system.lisp")`
loads them in another world. A variable goes with its `defvar` alone,
unless you write `(quokka-ui:save-with-value *levels*)` after it, which
sends its value too; an instance in it needs a `make-load-form` method. A
value that cannot be written, or a private object outside its private
store, stops the export and shows the way to it. A method on
`quokka-stores:object-for-export` says what is written in an object's
place.
In the terminal a system can have a **home**, a directory such as a Git
checkout (#330). Start the world with `--allow-write` naming it, and
`(quokka-ui:set-system-home "shop" "src/shop")` once; from then on
`commit-system` writes the packages that changed, leaving what stands
between the definitions as it is. After a `git pull`, or a change made in
another editor, `(quokka-ui:read-system-home "shop")` installs what changed
in the files and removes what was taken out. A definition changed on both
sides is a conflict: it lists them and installs none, and
`:conflicts :file` or `:conflicts :world` says whose to take. A commit
refuses to write over a file it has not read. A form that defines nothing by
name, a `progn` or an `eval-when`, is reported when it is new and not run:
load the file if it should be. To take up a checkout in a
new world, `(load "src/shop/system.lisp")`, set the home, and read it once.
A new package that came with a pull is loaded by hand first,
`(load "src/shop/extra.lisp")`, and added to the `define-system` if that
did not come with the pull. Save the world afterwards (`:save`): it
holds the text the files are compared with. Reading and writing a system of
more than a few dozen functions takes more steps than a form is allowed, so
start the world with `--budget 0`. In a browser, which has no disk, a system
with a home cannot be committed: `(quokka-ui:set-system-home "shop" nil)`
takes the home away.
*Export As Web Page shop*, or `(quokka-ui:export-as-web-page "shop")`,
makes one HTML file, `shop.html`, that runs the system's main view in any
browser from a double click (#329). It has the same files loaded into a new
world, so nothing else of yours is in it, and none of the environment. It is
not secret: whoever has the file can take the program apart. An error nobody
handles stops the program and offers *Restart* and *Save a report*. *Export
As Open Web Page shop* makes one with the environment in it, for someone who
wants to change the program. The page keeps the objects in the program's
journalled stores in the browser that opens it, and a newer version of the
page finds them there (#344): the application by the clause
`(:application-id "org.example.shop")` of its `define-system`, or else the
system's name, a store by its `:name` or the variable that holds it, so
change none of these between versions, and make the objects your files put
in a store in the same order, new ones last and none left out. Only stores
that are there when the page starts are kept. An object that was removed is
nil in the slots that still held it, and gone from a list that holds stored
objects only. In some browsers all pages
opened from a disk share one storage, so give a page you send to others an
`:application-id` nobody else will choose, and do not take the storage for a
secret place. Nothing else is kept, no variable and not the undo history. A
slot a class has gained gets its initform, one it has lost is kept for a
version that has it, and an object whose class is gone stays in the browser,
unread, until a version has the class again. If the program fails on what was kept,
its page offers *Open without the saved data*. A browser may clear what it
stores for a page that has not been opened for some time.
`(open-viewer 'some-viewer)` at the listener
splits the tile with the focus and shows a new viewer in the other half;
`docs/tutorials/tower-of-hanoi.md` builds one. A viewer lines up a list with
CLIM's `formatting-table`, `formatting-row` and `formatting-cell` (#301):
the page sizes the columns, and text written outside a cell is an error.
`text-field` binds a field to a place and `accepting-values` lays fields
out as a labelled form (#302); a presentation type checks what is typed
with a `parse-input` method, and a command whose `:when` asks
`viewer-fields-valid-p` says on its button why it does not apply.
A command may take an object after its viewer, `(v (card 'card))`, which
a row's `(command-button stream 'edit-card card)`, a right press on a card
or a click asked for by the command line supplies. An argument whose type
is a string, or has a `parse-input` method, can be typed instead: after
the command's name (*New System shop*), or on the next line when the
command line asks for it; text its `parse-input` refuses is told on the
line, which waits for another. A `command-button` given fewer arguments
than its command takes makes a button that starts the command on the
command line, which asks for the rest. `:confirm` asks first,
in a dialog over the tile (#303). `define-layout` names the places a
program's viewers go; `(open-layout 'name)` puts one beside the listener,
`(open-viewer 'class :slot :detail)` opens a viewer into a slot, and
`viewer-in-slot` says what is in one (#304).

The page's script is the host: it sizes each slice from how long the last
one took, hands the world's display messages to the renderer
(`www/renderer.js`, with `www/sexp.js`), and posts what the person does as
events. `crates/quokka-wasm/src/lib.rs` says why it is shaped that way. The
dev console of earlier phases, a line in and text out, is
`http://localhost:8080/console.html`.

The page can also start a program in place of the read-eval-print loop
(`Quokka::start`), which phase 4's environment uses (`docs/display.md`): the
world then draws through `%display` messages, which the page takes with
`take_messages`, and waits for the person through `%await-event`, which the
page answers with `post_event`. A world waiting for an event the page has not
posted is idle, and `run` returns false until one is posted.

A form after `#` in the address is evaluated once the world is up — typed
into the listener and entered, in the environment:
`http://localhost:8080/#(+ 1 2)`. Three scripts check the result of those
four commands, and CI runs them: `node scripts/smoke-wasm.mjs` loads the
bundle in Node, has a world answer, and drives the environment through the
renderer's model, comparing its text dump of the screen; it follows the
Tower of Hanoi and the Rolodex tutorials to the end (the gates of phases 5, 6
and 7, #332), from their own text: `scripts/tutorials.mjs` reads the code
blocks of a file in `docs/tutorials/`. A `lisp` block is typed form by form,
with a blank line between forms and none inside one; a line after a prompt
is typed and the lines under it are the answer it must give; a line such as
`New System hanoi` goes to the command line. So a change to a tutorial's code
is a change to its test, and what the prose claims is checked in
`smoke-wasm.mjs`, between the blocks. `node scripts/export-page-test.mjs` makes
web pages of both tutorials, plays them through the renderer's model and
leaves them in `target/pages/` to be opened; `node scripts/kept-test.mjs`
has several versions of a program read each other's data (#344); and
`scripts/smoke-browser.sh` opens both pages in a headless Chrome and looks
for the answer in each, and then runs `scripts/smoke-reload.mjs`, which
opens the environment with storage in real time, types a form, waits for its
checkpoint, types another, crashes the tab and asks a new one for both
(#226), and `scripts/smoke-export.mjs`, which types a small system in,
exports it, opens the saved file from the disk and presses a key (#329).
Both drive Chrome through `scripts/browser.mjs`. The page's
storage is `crates/quokka-wasm/www/worlds.js`, and `node
scripts/storage-test.mjs` runs it against a file system kept in memory, with
a tab that dies, and a write that fails, at every operation. A browser keeps old copies of the page's scripts;
`python3 -m http.server` sends no caching headers, so reload without the
cache after changing one.

---

## 3. Making a world

A **world** is a heap with everything in it. An **image** is a world saved to a
file. There are two ways to make one, and between them they form the
**bootstrap round** that the phase-2 fixpoint checks.

Use `--release`. A release build takes about 12 seconds for the cold build
and 30 for a rebuild (28 Nov 2026); a debug build is several times slower. The commands
below are written as `quokka ...`; through cargo they are
`cargo run --release -p quokka -- ...`.

### The cold build: a world from nothing

```bash
quokka build world.qi
```

`boot::build_image`, in Rust, runs these steps:
1. The interpreter reads the prelude and the compiler.
2. The interpreted compiler compiles both.
3. The compiled code is run, which installs it.
4. The library is loaded.
5. A heap scan proves nothing interpreted survived.

The world is then saved. Book chapter 32 explains it.

You can add your own files, compiled into the world before it is saved:

```bash
quokka build world.qi my-code.lisp
```

### The warm rebuild: a world remakes itself

```bash
quokka rebuild world.qi rebuilt.qi
```

This loads `world.qi` and calls `(quokka::%rebuild-world)`. The running world:
1. reads `lisp/prelude.lisp`, `lisp/compiler/compile.lisp` and every file in
   `lisp/library/` **from disk**, with its own reader;
2. compiles the prelude and the compiler with its own compiler, installing
   nothing until everything has compiled;
3. installs it all;
4. loads the library;
5. checks that every function the source defines was replaced.

The result is saved as `rebuilt.qi`. Book chapter 41 explains it.

A rebuild reads from disk, so this is how to try a change to the compiler or
the library without recompiling any Rust:

1. Edit `lisp/compiler/compile.lisp`, or any file in `lisp/library/`.
2. Run `quokka rebuild world.qi new.qi`.
3. Run `quokka new.qi` and try the change.

The prelude and the compiler are also built into the binary for the cold
build. Your change reaches *that* only after the next `cargo build`.

### The bootstrap round

```bash
quokka build c1.qi
```

**C1** is made by the interpreted compiler.

```bash
quokka rebuild c1.qi c2.qi
```

**C2** is made by C1's compiled compiler.

```bash
quokka rebuild c2.qi c3.qi
```

**C3** is made by C2's compiler.

What to expect today:
- C1 is 2,410,904 bytes; C2 and C3 are 2,435,744 each. A rebuild takes
  about thirty seconds.
- Every rebuild reports `(:FORMS 3985 :REPLACED 2819)`, and the numbers
  change with every form added to the library. A rebuild runs as one form
  with four hundred times an ordinary form's step budget (two billion steps;
  sixty times until #125, a hundred until #206, 150 until phase 5's step H,
  two hundred until #331), and its need grows with the library: about 201
  million steps in phase 2, a little over 300 million at phase 3's step B, a
  little over 750 million at phase 5's step H, a little over a billion at
  phase 7's step H.
  A rebuild that runs out says `BudgetExhausted`.
- `cmp c2.qi c3.qi` still reports differences, and that is expected. The
  library's `gensym` starts from `*gensym-counter*` = 0 in every rebuild, so
  its names repeat exactly (#72), but the machine still makes a few gensyms of
  its own (rewriting lambda lists) from a counter that keeps rising; the image
  checksum covers those names, and the header counts saves.
- **The fixpoint** (phase 2's gate, chapter 42) ignores exactly those
  differences, and checks everything else:
  ```bash
  cargo test -p quokka-bootstrap --test differential -- the_compiler_reproduces_itself a_rebuilt_world_is_the_same_world
  ```
  The first test compares every named compiled function in C1, C2 and C3. The
  second compares C2 and C3 word by word as whole worlds. Both build their own
  C1, C2 and C3 from the source in the binary. When one fails, it writes
  `target/fixpoint/c1.txt`, `c2.txt` and `c3.txt`, one description per
  function, and `diff` between them shows what changed.

---

## 4. Running the tests

### Everything, before a commit

CI checks every push for compliance: the native tests, SBCL, ansi-test, both
WebAssembly builds and the page in a browser. The two compute-heavy runs —
the whole suite under GC torture, and again under wasmtime — are left to
this script on your machine, and to the "Run workflow" button on GitHub.

```bash
./scripts/check.sh
```

Run this before every commit. With Rust already built it takes about
fifteen minutes when `wasmtime` is installed, so it is worth running in a
second terminal. The last two steps, GC torture and the suite under
WebAssembly, run side by side, each test binary under torture in a process of
its own (most of them build a world first, which no thread of theirs can
share), and print their output one after the other when all are done;
if either fails the script says so at the end and exits 1. It runs:
1. the book's structure;
2. formatting and clippy;
3. the native build and every test;
4. that every test is in a test directory;
5. the differential test coverage, the compiler's and the library's file
   lists, and the SBCL oracle;
6. the licences of the dependencies, with `cargo-deny` installed, and
   rustdoc;
7. the browser build, and, with `wasm-pack` and `node` installed, the page:
   its bundle, a world for it, a form answered in a JavaScript engine
   (`scripts/smoke-wasm.mjs`), the page's storage
   (`scripts/storage-test.mjs`), applications exported as web pages
   (`scripts/export-page-test.mjs`), and in a headless Chrome
   (`scripts/smoke-browser.sh`, with storage, a tab that dies and an exported
   page, skipped without one);
8. GC torture;
9. the WebAssembly tests under `wasmtime`.

The book comes first because it takes a moment, and a missing chapter should
not have to wait for two and a half minutes of compiling to be reported.

**Use its exit code, not its output.** Piping it into `grep` or `tail` hides a
failure, because the pipe succeeds whatever happened. The safe form is:

```bash
if ./scripts/check.sh > /tmp/check.log 2>&1; then echo ok; else tail -40 /tmp/check.log; fi
```

### One half at a time

The prose changes far more often than the VM underneath it, so the two halves
can be run apart:

```bash
./scripts/check.sh book
```

```bash
./scripts/check.sh code
```

`book` runs the book checks alone. It uses no cargo, so it works in a checkout
with no Rust toolchain installed, and it finishes at once. `code` runs
everything else. With no argument you get both, which is what to run before a
commit; CI runs the book as a job of its own in either case.

### Rust tests only

```bash
cargo test --workspace
```

```bash
cargo test -p quokka-vm --lib heap::
```

The second runs one module's unit tests.

```bash
cargo test -p quokka-bootstrap --test differential tier1::reader
```

That runs one differential file.

```bash
cargo test -p quokka --test gate
```

That runs phase 3's gate through the real `quokka` program: it builds a
world with the binary and types a session at it (#133).

```bash
cargo test -p quokka-wasm
```

That runs the world's half of phase 4's gate: the browser host, events and
display messages, driven from Rust. The page's half is the two smoke
scripts in §2, *In the browser*, which `check.sh` runs when `wasm-pack` and
`node` are installed.

Test builds are optimised (`[profile.test]`
in `Cargo.toml`), because the time goes into running Lisp, not compiling Rust.

Tests live in two places, and the difference matters (CLAUDE.md, *Where tests
live*):
- **Unit tests**, in `crates/*/src/unit/`, can see private items.
- **Integration tests**, in `crates/*/tests/`, see only the public API, as a
  host does.
- The tests of `host`, `image` and `lambda_list` that set their cases up with
  the interpreter are integration tests in `crates/quokka-bootstrap/tests/`,
  since `quokka-vm` cannot reach the interpreter (#29).

### The step benchmark

```bash
cargo test -p quokka-bootstrap --test steps
```

This counts what 60 common forms cost in steps of the machine (a function
call, a generic function call, `slot-value`, `make-instance`, a caught error
and so on) and fails if one costs more than `tests/steps/baseline.txt` allows.
The forms are in `tests/steps/forms.txt` and what they refer to in
`tests/steps/setup.lisp`. A form that costs millions of steps, such as
redisplaying a list of a hundred rows, is run fewer times than a thousand:
its line names the count, `redisplay-100-rows (10 times): ...`. Steps are
the same on every computer, so the test needs no quiet machine, and it runs
with the rest in `check.sh`.

After a change that makes forms cheaper, or that adds a form, write the
baseline again and commit it with the change:

```bash
STEPS_UPDATE=1 cargo test -p quokka-bootstrap --test steps
```

A count that has to rise, because a fix costs something, is raised the same
way, and the commit says why (#169).

### Profiling Lisp

Where the steps of a form go, by Lisp function, comes from a sampling
profiler built into the machine behind the `step-profile` feature (#169):

```bash
cargo test --release -p quokka-wasm --features step-profile profile_ -- --ignored --nocapture
```

runs the measurements, forms at the listener (alone and beside the Tower
of Hanoi), keys at the Tower of Hanoi and packages chosen in the browser,
and prints each function's *self* and *inclusive* share of the samples. The machine underneath is profiled with an ordinary native
profiler (`sample` on macOS) on `quokka` running a loop. Measure the page
warm: a browser compiles wasm again at a higher tier after a while.

### Differential tests

`tests/lisp/*.lisp` are ordinary Common Lisp files, each with a `.expected`
baseline of one line per form (`=> value` or `!! error`). Each file runs in
several **legs**, and every leg must match the baseline:

| leg | test name | reads with | prints with |
| --- | --- | --- | --- |
| interpreted (tier 0 files only) | `lists` | the Rust reader | the Rust printer |
| compiled, cold-built world | `compiled::lists`, `tier1::reader` | the image's Lisp reader | the image's Lisp printer |
| compiled, rebuilt world | `a_rebuilt_world_passes_every_differential_file` | the same | the same |
| SBCL | `./scripts/oracle.sh` | SBCL | SBCL |

**Tier 0** files (17) run in every leg. **Tier 1** files (56) use the library,
which the interpreter never learns, so they skip the interpreted leg.
`tests/lisp/README.md` lists what a test file must not contain. In short: no
bignums in a tier-0 file, no printed functions, nothing the standard leaves unspecified, and no
binding of `COMMON-LISP` symbols other than the standard special variables.

To run SBCL on one file and see its output:

```bash
sbcl --script scripts/oracle.lisp tests/lisp/reader.lisp
```

### Other checks

| | |
| --- | --- |
| GC torture: collect at every mutation boundary, verify the heap | `cargo test -p quokka-vm -p quokka-bootstrap --features quokka-vm/gc-torture` |
| the tests under WebAssembly | `CARGO_TARGET_WASM32_WASIP1_RUNNER="wasmtime --dir=. --dir=$PWD" cargo test -p quokka-vm -p quokka-bootstrap --target wasm32-wasip1` |
| the browser build | `cargo build -p quokka-vm -p quokka-wasm --target wasm32-unknown-unknown` |
| that every test is in a test directory (and each crate's size) | `./scripts/check-test-placement.sh` |

The slowest tests are the rebuild and fixpoint tests, about 75 seconds
together (28 Nov 2026). They rebuild the system twice, and share the two rebuilt worlds.

**If the fixpoint fails** after a change to the compiler, the prelude or the
library, the change made the compiler compile itself differently. Read
`diff target/fixpoint/c1.txt target/fixpoint/c2.txt`, and find out why before
doing anything else. Chapter 34 gives one way this can happen: a tier-1 macro
that expands differently from the prelude's. Chapter 43 shows how the
library's `setf` avoids it: a place the prelude knows goes to the prelude's
own `%setf-known-place`. Chapter 53 gives another: a compiler macro
(`define-compiler-macro`) in the library for a function the compiler calls.
The compiler applies compiler macros, so one would rewrite the compiler's
own calls in C2 and not in C1. Keep the library free of them.

### ansi-test: conformance, measured

ansi-test is the Common Lisp conformance suite (#60). It is not part of
`check.sh`: it takes about five minutes and fetches the suite over the
network the first time, so it has a script and a CI job of its own.

```bash
scripts/ansi-test.sh
```

The script clones the suite into `target/ansi-test/` at the commit it pins,
runs the eighteen groups Quokka is measured by (`arrays` joined in #67,
`types-and-classes` and `objects` in #124, `conditions` in #125), and fails
if a test listed in
`tests/ansi/baseline.txt` no longer passes: that list only grows. When a
change makes more tests pass, record them:

```bash
ANSI_TEST_UPDATE=1 scripts/ansi-test.sh
```

That rewrites the baseline and the summary in `docs/ansi-test.md`; commit
both with the change. Every result, with its detail, is in
`target/ansi-test-results.txt`. A test reported as *needs X* uses something
Quokka lacks; whether X is deferred or a gap in tier 1 is decided by
`tests/ansi/deferred.lisp`. That holds even when its assertion is satisfied: a
test that expects an error from a form using a missing operator gets its
error from the operator being missing, so it is *needs X* and never a pass.
`tests/ansi/README.md` explains the files and how
to run a few test files only. To run a few groups as the full run reaches
them, and see what does not pass, without touching the baseline:

```bash
ANSI_TEST_GROUPS=cons,packages cargo test --release -p quokka-bootstrap --test ansi -- --ignored --nocapture
```

A failure SBCL shares is listed in `tests/ansi/deferred.lisp` with
`%follows-sbcl`, after asking SBCL, and then counts as explained.

---

## 5. Adding things

### A differential test

1. Write `tests/lisp/NAME.lisp`.
2. Make its baseline. **Tier 0**, from Quokka's interpreter:
   ```bash
   cargo run -p quokka -- bootstrap --run tests/lisp/NAME.lisp > tests/lisp/NAME.expected
   ```
   **Tier 1**, from SBCL, since the interpreter cannot run it:
   ```bash
   sbcl --script scripts/oracle.lisp tests/lisp/NAME.lisp > tests/lisp/NAME.expected
   ```
3. List it in `crates/quokka-bootstrap/tests/differential.rs`: tier 0 in
   `differential_cases!`, tier 1 in `tier1_cases!`.
   `scripts/check-differential.sh` fails if you forget.
4. Read the baseline before committing it. A baseline is a claim about what is
   *right*. For tier 0, `./scripts/oracle.sh` then checks it against SBCL.

**Which SBCL.** A baseline is one SBCL's answer, and versions differ: 2.6.0
signals a `destructuring-bind` mismatch as something other than the
`program-error` 2.6.10 signals. `scripts/sbcl.pin` names the version the
baselines were made with. CI builds exactly that one and refuses any other;
`oracle.sh` on your machine only says so when yours differs. Make a baseline
with the pinned version. To move the pin, change the file, regenerate every
baseline with the new SBCL, and commit them together.

### A file in the library

The tier-1 library, `lisp/library/`, is loaded in a fixed order by **two**
builders, and both lists must change:

1. `boot::LIBRARY` in `crates/quokka-bootstrap/src/boot.rs`, for the cold build.
2. `%library-files` in `lisp/library/rebuild.lisp`, for the warm rebuild. A
   test (`the_rebuild_reads_the_library_the_cold_build_loads`) fails if the
   two lists differ.

A file that belongs to the environment, and not to what a program runs on,
goes into `boot::ENVIRONMENT` too, and is then left out of the world an
exported application gets. No file outside that list may call a function of
one inside it; `an_application_world_calls_nothing_it_lacks` names the call.

Two library files are data generated once from SBCL, and are regenerated by
their scripts rather than edited: `cl-symbols.lisp`
(`sbcl --script scripts/generate-cl-symbols.lisp`) and `char-names.lisp`, the
names of the 256 Latin-1 characters
(`sbcl --script scripts/generate-char-names.lisp > lisp/library/char-names.lisp`).

**One package for every file.** The prelude, the compiler and every library
file define their names in `QUOKKA`, so a name defined in two files is one
symbol, and the later file's definition replaces the earlier for every
caller. `scripts/check-lisp-names.sh` fails for such a name unless
`scripts/lisp-names-allowed.txt` lists it with the reason the replacement is
meant; rename a helper rather than list it.

**`packages.lisp` stays last.** Its final form puts every symbol the Rust
reader has made into a package, and only symbols that exist by then are
placed. A special variable must be **proclaimed before anything binds it**: a
`let` of a variable not yet `defvar`'d compiles to an ordinary local
(chapter 40).

### A primitive

Rule 1 says Lisp first, so check whether it can be Lisp. If it can't:
1. Add a `Prim` variant, its row in `TABLE` (`crates/quokka-vm/src/primitives.rs`),
   and its implementation.
2. Add its name to the pinned list in `src/unit/primitives.rs`.

A primitive is Rust that could not be Lisp, so the issue for the step should
say why this one could not, and how it stays bounded (rule 9). The fuzz test
covers it without being told.

### A book chapter

1. Add it to `book/src/SUMMARY.md`.
2. Add a row to the table in `book/src/what-has-to-be-built.md`.
3. Add new terms to `book/src/glossary.md`, which is in alphabetical order,
   each with an `<a id="..."></a>` line so that other entries can link to it.

`scripts/check-book.sh` checks that every chapter listed exists, and, with
`scripts/check-book-code.mjs`, that every code block defining something the
system defines is the system's code (#289). A line holding `...` marks a
cut, and between cuts the block's lines, indentation aside, follow one
another in one source file exactly, with only blank lines and comments left
out. A block that shows a first version on purpose has `<!-- historical -->`
on the line above its fence, and one that simplifies a real definition to
explain it `<!-- example -->`; each also says so in the text.
`scripts/check-book-chapters.mjs`, run by it too, fails for a "chapter N"
in the prose that names no chapter in `SUMMARY.md` (#295); it cannot tell
a number that names the wrong chapter. CLAUDE.md, *The book*, has the rules
for writing one.

### A mock-up of the environment

The environment's mock-ups are plain HTML pages in `book/src/mockups/`,
listed in its `index.html`, sharing `mockups.css` and `mockups.js`. A page's
steps are its buttons; the first is what the HTML holds, and later ones are
passed to `mockupSteps`. A book chapter can link a page or embed one of the
PNGs in `book/src/mockups/png/`, which are made by

```bash
scripts/render-mockups.sh
```

from the repository root, with Chrome or Chromium installed. Run it again
after changing a page, and commit the PNGs with it; name pages after the
script to render only those.

A page that illustrates a tutorial in `docs/tutorials/` says so with
`<meta name="figure-size" content="760x500">`, one size for each step if
they differ. Its PNGs are then rendered at that size in figure mode
(`#step=N&figure`), which hides the page's heading, step buttons and
caption and leaves only the screen; the tutorial writes its own caption
under each one.

---

## 6. How work is done here

- **An issue before code.** Every step or decision gets an issue in
  `quokka-lisp/quokka-lisp` first, with the options written out. Decisions
  reached in discussion go into it as comments.
- **A commit references its issue**, and closes it where it fits.
- **`check.sh` passes before every commit.** CLAUDE.md rule 2: native and
  WebAssembly, every commit.
- **Keep this manual true.** A step that changes a command, a flag or a file
  list changes this manual in the same commit.

---

## 7. When something goes wrong

| symptom | cause | what to do |
| --- | --- | --- |
| *can't find crate for `core`* | a non-rustup `cargo` on your `PATH` (§1) | put `~/.cargo/bin` first |
| *image format 10, but this build reads 11* | the image format changed since the file was saved | make a new one with `quokka build` |
| `quokka rebuild` fails with *not found: lisp/prelude.lisp* | run from somewhere other than the repository's root | `cd` to the root |
| *gave up after the step budget* | the form ran longer than the REPL allows one line, usually an infinite loop | a form gets 5,000,000 steps, about a third of a second (`EVAL_BUDGET` in `crates/quokka/src/world.rs`). For a computation that is merely long, start the world with `quokka --budget N world.qi`, or `--budget 0` for no limit. The form runs its cleanups before it is given up |
| *out of heap* | what the program holds no longer fits, or one object was asked for that is larger than the heap may grow | it is a `storage-condition`, signalled with an eighth of the heap in reserve: a `handler-case` that names it can let something go, and unhandled the form ends with the world as it was. What filled the heap is still there; set the variable that holds it to nil. A handler for `error` does not see it |
| `WARNING: undefined function: NAME` (or `variable`), on standard error | a definition in the line, file or listener entry just finished names something nobody has defined | usually a misspelt name. Two definitions that refer to each other draw no warning if they arrive together: in one file, or one `load`. `(handler-bind ((warning #'muffle-warning)) ...)` silences one. It is on standard error, so `quokka world.qi < file > out` keeps it out of `out` |
| `quokka: no world to run` | `quokka` was started without a world | `quokka build world.qi` once, then `quokka world.qi` |
| `check.sh` "passed" but CI failed | its output was piped, and the pipe's success hid the failure (§4) | use the exit-code form |
