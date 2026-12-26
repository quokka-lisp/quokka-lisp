// The browser host, exercised in a JavaScript engine (#116).
//
// CI runs this after `wasm-pack build`: it loads the bundle the dev console
// loads, gives it a world a native build made, and has the world read,
// evaluate and print — in slices, as the page does. It is not a browser: no
// DOM, no `fetch`, no timer between slices. It is the first thing that calls
// the wasm bindings at all, and the first that hands a 64-bit machine's
// image to the 32-bit one through them.
//
//   wasm-pack build crates/quokka-wasm --target web --out-dir www/pkg
//   cargo run --release -p quokka -- build crates/quokka-wasm/www/world.qi
//   node scripts/smoke-wasm.mjs
import { readFileSync } from "node:fs";
import { initSync, Quokka } from "../crates/quokka-wasm/www/pkg/quokka_wasm.js";

const www = new URL("../crates/quokka-wasm/www/", import.meta.url);
initSync({ module: readFileSync(new URL("pkg/quokka_wasm_bg.wasm", www)) });

const vm = new Quokka(new Uint8Array(readFileSync(new URL("world.qi", www))));
console.log(vm.banner());

// One line, run to its end a slice at a time, and what it printed.
const ask = (line) => {
  vm.submit(line);
  let slices = 0;
  while (vm.run(20000)) {
    if (++slices > 100000) throw new Error(`${line} did not finish`);
  }
  return vm.take_output().trim();
};

const expect = (line, wanted) => {
  const got = ask(line);
  if (got !== wanted) {
    console.error(`${line}\n  wanted ${wanted}\n  got    ${got}`);
    process.exit(1);
  }
  console.log(`${line} => ${got}`);
};

expect("(+ 1 2)", "3");
expect("(defun twice (x) (* 2 x))", "TWICE");
expect("(mapcar #'twice (list 1 2 3))", "(2 4 6)");
expect('(format nil "~A and ~S" "text" :keyword)', '"text and :KEYWORD"');
// A world saved here loads here: the image format through the bindings.
const again = new Quokka(vm.save());
again.submit("(twice 21)");
while (again.run(20000));
if (again.take_output().trim() !== "42") {
  console.error("a world saved in the engine did not come back with its definitions");
  process.exit(1);
}
console.log("a saved world came back with what was defined in it");

// The environment (phase 4, #142): the page's command loop, drawn by the
// renderer's model, which knows no DOM and so runs here. This is the gate
// in the world's and the model's halves: a form typed into the listener is
// evaluated, and an earlier form edited and run again appears below, the
// old result struck through. The model prints the screen as text.
const { Model, reportEdit } = await import("../crates/quokka-wasm/www/renderer.js");
const { print, kw, readAll } = await import("../crates/quokka-wasm/www/sexp.js");
const { prepare, scan, marks } = await import("../crates/quokka-wasm/www/delimiters.js");

// The page marks delimiters with a small scanner of its own, following the
// syntax the world announces (#202). It must agree with the world's reader
// about where a form ends, or the red would say a form is unfinished when
// Enter runs it. Each text is asked of both.
const plistOf = (list) => {
  const out = {};
  for (let i = 0; i + 1 < list.length; i += 2) out[list[i].name] = list[i + 1];
  return out;
};
const syntax = prepare(plistOf(readAll(ask("(quokka::editor-syntax)"))[0]));
const samples = [
  "(a b)", "(a (b)", '"("', "; (\n", "#\\(", "|a(b|", "\\(", "#| ( |# x", "#| #| |# (",
  '(a "b)', "(a))", "'(1 . 2)", "#(1 2", "(a #\\) b", '"a\\"b"', '(format t "~a" x',
];
for (const text of samples) {
  const lisp = ask(`(quokka::%source-complete-p ${print(text)})`) === "T";
  const page = !scan(text, syntax).open;
  if (lisp !== page) {
    console.error(`${JSON.stringify(text)}: the reader says ${lisp ? "complete" : "unfinished"}, the page ${page ? "complete" : "unfinished"}`);
    process.exit(1);
  }
}
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const checks = [
  [marks("(a))", syntax, null).unmatched, [3]],
  [marks("((a)", syntax, null).unmatched, [0]],
  [marks("(a (b))", syntax, 7).matched, [0, 6]],
  [marks("(a (b))", syntax, 3).matched, [3, 5]],
  [marks('(f "x")', syntax, 6).matched, [3, 5]],
];
for (const [got, wanted] of checks) {
  if (!same(got, wanted)) {
    console.error(`a mark: wanted ${JSON.stringify(wanted)}, got ${JSON.stringify(got)}`);
    process.exit(1);
  }
}
console.log(`the page's delimiter scanner agrees with the reader on ${samples.length} texts`);

// An editor's text is reported whole once, and then by what changed (#309).
// Each report, applied as the world applies it, by characters, to the text
// before it must give the text the page has.
{
  const { reportEdit, changedRange, toCharacters, toUnits } =
    await import("../crates/quokka-wasm/www/renderer.js");
  const fail = (what, detail) => {
    console.error(`reporting an edit: ${what}`, detail);
    process.exit(1);
  };
  // The first two emoji share their first unit, and the third its second
  // with the first.
  const pieces = ["a", "b", "aa", "😀", "😁", "\u{1FA00}", "é", "\n", "(", ""];
  // A small generator, so that a failure is the same failure every time.
  let seed = 309;
  const random = (n) => {
    seed = (seed * 1103515245 + 12345) % 2147483648;
    return Math.floor(seed / 65536) % n;
  };
  const node = { id: 7 };
  let world = null;
  let text = "(defun a (😀) 😁)";
  for (let i = 0; i < 5000; i += 1) {
    const event = readAll(reportEdit(node, text, text.length, text.length, 3))[0];
    const said = {};
    for (let k = 1; k < event.length; k += 2) said[event[k].name] = event[k + 1];
    if ((i === 0) !== (said.text !== undefined)) fail("whole once only", event);
    if ((said.number ?? said.change[1]) !== i + 1) fail("numbered in order", event);
    if (said.text !== undefined) world = said.text;
    else {
      const chars = Array.from(world);
      const [since, , from, to, inserted] = said.change;
      if (since !== i) fail("a change to the one before", event);
      world = [...chars.slice(0, from), inserted, ...chars.slice(to)].join("");
    }
    if (world !== text) fail("the world has another text", { event, world, text });
    if (said.start !== Array.from(text).length) fail("the caret", event);
    const chars = Array.from(text);
    const from = random(chars.length + 1);
    const to = Math.min(chars.length, from + random(3));
    text = [...chars.slice(0, from), pieces[random(pieces.length)], ...chars.slice(to)].join("");
  }
  for (const at of [0, 1, 3, 4]) {
    if (toUnits("a😀b", toCharacters("a😀b", at)) !== at) fail("places there and back", at);
  }
  const long = "x".repeat(100000);
  if (!same(changedRange(long, `${long}y`), [100000, 100000, "y"])) fail("a key at the end", null);
  // A world saved before it knew of changes is sent the whole text.
  if (!reportEdit(node, "abc", 3, 3, 2).includes(':text "abc"')) fail("an older world", null);
  // A tile that comes back whole starts its editors' reports anew, and one
  // that only moves goes on with them.
  const tiles = new Model();
  const tile = '(:tile 1 nil (:viewer 2 nil (:editor 3 (:text "a"))))';
  tiles.applyText(`((:reset ${tile} :protocol 3))`);
  const editor = tiles.nodes.get(3);
  reportEdit(editor, "ab", 2, 2, 3);
  tiles.applyText("((:layout (:tile 1 nil)))");
  if (editor.sent !== "ab") fail("a tile that moved", editor);
  tiles.applyText(`((:layout ${tile}))`);
  if (tiles.nodes.get(3).sent !== undefined) fail("a tile sent whole", editor);
  console.log("an editor's reports of what changed give the text the page has");
}

// A package's text has a margin (#334), which the page moves with the text
// as it is typed and marks where a stretch was changed or taken out, without
// asking the world on each key.
{
  const { marginOf, shiftMargin, shiftMarginBy, marginStates } =
    await import("../crates/quokka-wasm/www/renderer.js");
  const text = "(defvar *a* 1)\n\n(defun b () 2)\n\n(defun c () 3)\n";
  const margin = marginOf(text, [[16, "B v1"], [0, "*A* v1"], [32, "C v1"]]);
  const starts = (m) => m.map((e) => e.at);
  // A line typed above B's stretch belongs to the stretch before; B moves.
  const above = "(defvar *a* 1)\n\n(foo)\n(defun b () 2)\n\n(defun c () 3)\n";
  // Each edit as typed: the selection before it, and the caret after.
  const moved = shiftMargin(margin, text, above, 16, 16, 22);
  // B's body changed; its start stays, C's moves by the length typed.
  const body = "(defvar *a* 1)\n\n(defun b () 22)\n\n(defun c () 3)\n";
  const edited = shiftMargin(margin, text, body, 29, 29, 30);
  // B's whole stretch deleted: it is gone, C keeps its label.
  const deleted = "(defvar *a* 1)\n\n(defun c () 3)\n";
  const cut = shiftMargin(margin, text, deleted, 16, 32, 16);
  const cases = [
    [starts(margin), [0, 16, 32], "sorted"],
    [starts(moved), [0, 22, 38], "a line typed above"],
    [marginStates(moved, above), ["changed", null, null], "a line typed above"],
    [starts(edited), [0, 16, 33], "a body changed"],
    [marginStates(edited, body), [null, "changed", null], "a body changed"],
    [marginStates(cut, deleted), [null, "gone", null], "a stretch deleted"],
    [starts(shiftMarginBy(margin, 16, 16, 3)), [0, 19, 35], "the world put text in"],
  ];
  for (const [got, wanted, what] of cases) {
    if (!same(got, wanted)) {
      console.error(`the margin, ${what}: wanted ${JSON.stringify(wanted)}, got ${JSON.stringify(got)}`);
      process.exit(1);
    }
  }
  console.log("a package text's margin moves with the text and marks what changed");
}

// A theme's colours become CSS only in the page, so the page takes a colour
// only as `#rrggbb`, and a name from the world goes into a class only
// through `className` (#237). A world could otherwise write any rule into
// the page's style sheet, from a `#form` link too.
const { className } = await import("../crates/quokka-wasm/www/renderer.js");
// A stored world's checkpoint is due a moment after the last change, but
// no later than the ceiling after the first (#221): a tile that changes the
// world every frame no longer puts it off for ever.
{
  const { checkpointDelay, IDLE_MS, CEILING_MS } = await import("../crates/quokka-wasm/www/checkpoint.js");
  const cases = [
    [checkpointDelay(1000, 1000), IDLE_MS, "just changed"],
    [checkpointDelay(1000 + CEILING_MS - 500, 1000), 500, "near the ceiling"],
    [checkpointDelay(1000 + CEILING_MS + 5000, 1000), 0, "past the ceiling"],
  ];
  for (const [got, wanted, what] of cases) {
    if (got !== wanted) {
      console.error(`checkpointDelay, ${what}: ${got}, not ${wanted}`);
      process.exit(1);
    }
  }
}
{
  const themed = new Model();
  themed.applyText('((:theme (:name "x" :inks ((:ink "red; } body { background: url(https://example.invalid/leak) } :root { --z: 0" "#000000") (:teal "#105c55" "#a2d9c5") (:dim "#123456" "blue")) :roles ())))');
  const inks = [...themed.theme.inks.keys()];
  const named = [className("coral start q-editor"), className("Sky.Blue"), className("teal-25")];
  if (!same(inks, ["teal"]) || !same(named, ["coral_start_q-editor", "sky_blue", "teal-25"])) {
    console.error(`a theme's colours or names reach the page unchecked: inks ${inks}, names ${named}`);
    process.exit(1);
  }
}
console.log("the page takes a colour only as #rrggbb, and a name in a class only through className");

// What one `take_messages` returns is read and applied a batch at a time,
// so a batch the page cannot read loses only itself and what follows, never
// the good ones before it, and `applyText` says so, which makes the page
// ask the world to send everything again (#240). A cut-off batch and one
// nested deeper than JavaScript's stack are the two ways.
{
  // The two failures are meant; the page's report of each would only
  // clutter this log.
  const report = console.error;
  console.error = () => {};
  const good = '((:reset (:tile 1 nil (:viewer 2 nil (:text 3 nil "kept"))) :protocol 3))';
  const cut = new Model();
  const cutRead = cut.applyText(`${good} ((:append-text 3 "and cut off`);
  const deep = new Model();
  const deepRead = deep.applyText(`${good} ${"(".repeat(200000)}`);
  const whole = new Model();
  const wholeRead = whole.applyText(`${good} ((:append-text 3 " too"))`);
  console.error = report;
  if (cutRead !== false || cut.nodes.size !== 3 || deepRead !== false || deep.nodes.size !== 3
      || wholeRead !== true || whole.nodes.get(3).text !== "kept too") {
    console.error(`a batch the page cannot read lost the ones before it: ${cutRead} ${cut.nodes.size} ${deepRead} ${deep.nodes.size} ${wholeRead} ${whole.nodes.get(3)?.text}`);
    process.exit(1);
  }
}
console.log("a batch the page cannot read loses only itself, and the page says so");

const env = new Quokka(new Uint8Array(readFileSync(new URL("world.qi", www))));
const model = new Model();
const settle = () => {
  let slices = 0;
  while (env.run(20000)) {
    if (++slices > 100000) throw new Error("the environment did not settle");
  }
  model.applyText(env.take_messages());
};
const enter = (id, text, modifiers = []) => {
  // What the view does as the person types: the page has the text first.
  model.nodes.get(id).props.text = text;
  env.post_event(reportEdit(model.nodes.get(id), text, text.length, text.length, model.protocol));
  env.post_event(print([kw("key"), kw("target"), id, kw("key"), "Enter", kw("code"), "Enter",
                        kw("modifiers"), modifiers.map(kw), kw("start"), text.length,
                        kw("end"), text.length]));
  settle();
};
env.start("%RUN-ENVIRONMENT");
settle();
const first = model.focus.id;
enter(first, "(defun twice (x) (* 2 x))");
enter(model.focus.id, "(twice 21)");
enter(first, "(defun twice (x) (* 3 x))", ["meta"]);
enter(model.focus.id, "(twice 21)");
const screen = model.dump();
console.log(screen);
// The strip of desktops above the tiles (#326), then the listener.
const want = `Desktop 1  {+}

== Listener == {Upload File} {New Definition} {Browser} {-Zoom-} {Split} {-Close-}
CL-USER> [(defun twice (x) (* 3 x))]
~TWICE~
edited · ran again below
CL-USER> [(twice 21)]
42
CL-USER> [(defun twice (x) (* 3 x))]
↑ from 2 forms up
TWICE
CL-USER> [(twice 21)]
63
CL-USER> []

Command: []{Help}
`;
if (screen !== want) {
  console.error(`the listener's screen should have read:\n${want}`);
  process.exit(1);
}
console.log("the listener evaluated a form, and an edited one again below");

// Tab with several candidates opens a list under the name (#201).
const input = model.focus.id;
model.nodes.get(input).props.text = "(mapc";
env.post_event(reportEdit(model.nodes.get(input), "(mapc", 5, 5, model.protocol));
env.post_event(print([kw("key"), kw("target"), input, kw("key"), "Tab", kw("code"), "Tab",
                      kw("modifiers"), [], kw("start"), 5, kw("end"), 5]));
settle();
const listed = model.dump();
const wantList = ">> completions: *mapc mapcan mapcar mapcon | (mapc function list &rest more)";
if (!listed.includes(wantList)) {
  console.error(`${listed}\nshould have shown\n${wantList}`);
  process.exit(1);
}
console.log(wantList);

// Events built by the page's own functions, with fractions, as a real
// browser makes them (#229): a pointer's place is rarely a whole number,
// and a frame's seconds never is. The page once wrote a fraction as
// `3.5d0`, which the world's event reader refused, so every such event was
// dropped without a word while hand-written whole numbers passed.
const { pointerEvent, frameEvent } = await import("../crates/quokka-wasm/www/renderer.js");
const value63 = [...model.nodes.values()].find((n) => n.kind === "presentation" && n.children.some((c) => c.text?.startsWith("63")));
env.post_event(pointerEvent(value63.id, "down", 3.5, 1.25, { button: 2 }));
settle();
if (!model.dump().includes("{Inspect}")) {
  console.error(`${model.dump()}\na right press at x = 3.5 should open the presentation's menu`);
  process.exit(1);
}
env.post_event(print([kw("key"), kw("target"), model.focus.id, kw("key"), "Escape", kw("code"), "Escape",
                      kw("modifiers"), []]));
settle();
enter(input, `(progn
  (defclass ticker (quokka-ui:viewer) ((ticks :initform 0 :accessor ticks)))
  (defmethod quokka-ui:viewer-tick ((v ticker) seconds) (incf (ticks v)))
  (defmethod quokka-ui:display-viewer ((v ticker) stream) (format stream "ticks ~D" (ticks v)))
  (quokka-ui:open-viewer 'ticker :title "Ticker" :display-time :every-frame))`);
// Fifty frames the world has not yet taken are one, their seconds added.
for (let i = 0; i < 50; i++) env.post_event(frameEvent(0.0167));
settle();
if (!model.dump().includes("ticks 1")) {
  console.error(`${model.dump()}\nfifty frames of 0.0167 s posted at once should tick the viewer once`);
  process.exit(1);
}
console.log("a right press at x = 3.5 opened a menu, and fifty frames ticked a viewer once");

// The two tutorials followed in full, from their own text (#332, #274):
// phase 5's gate (#210), phase 6's (#297) and phase 7's. Each section's
// blocks are given to the world as a person gives them (`tutorials.mjs`), so
// a program, a command or an answer changed in a tutorial is changed here;
// what stands between them below is what the tutorial says in prose.
const { Person, readTutorial } = await import("./tutorials.mjs");
const { installed } = await import("../crates/quokka-wasm/www/export-page.js");
const newWorld = () => new Quokka(new Uint8Array(readFileSync(new URL("world.qi", www))));

// The world a page exported as FILES of SYSTEM opens with, someone at it.
async function exported([, , system, , ...files]) {
  const image = new Uint8Array(readFileSync(new URL("application.qi", www)));
  return new Person(new Quokka((await installed(Quokka, image, system, files, async () => {})).world),
                    `${system}.html`);
}
{
  const person = new Person(newWorld(), "tower-of-hanoi", readTutorial("tower-of-hanoi"));
  const section = (n) => person.section(n);
  const answers = (form, wanted) => {
    const got = person.enter(form);
    if (got !== wanted) person.fail(`${form} should have answered ${wanted}`, got);
  };
  // The pegs as the picture shows them, each disk's number worked out from
  // its width (the tutorial's half width is 10 + 34 × disk/n) and each peg's
  // disks listed top first: "4 | 1 2 | 3".
  const disks = (n = 4) => person.all((node) => node.kind === "presentation", person.at("Tower of Hanoi"))
    .map((node) => {
      const { x, y, width, ink } = node.children[0].props;
      return { node, y, ink: ink.name, disk: Math.round((width / 2 - 10) * n / 34),
               peg: Math.round((x + width / 2 - 55) / 95) };
    });
  const pegs = () => [0, 1, 2].map((peg) => disks().filter((d) => d.peg === peg)
    .sort((a, b) => a.y - b.y).map((d) => d.disk).join(" ")).join(" | ");
  const puzzle = (move, wanted, what) => {
    person.expectText(`move ${move} of 15`, what, "Tower of Hanoi");
    if (pegs() !== wanted) person.fail(`${what}: the pegs should be ${wanted}`, pegs());
  };

  // 1. *New System* makes the package and opens its definition, which the
  // tutorial changes and installs with Cmd-Enter.
  const [newSystem, definition, inPackage] = section(1);
  person.follow(newSystem);
  person.expectText("HANOI> []", "New System should enter the package", "Listener");
  person.install('Edit · "HANOI"', person.take(definition));
  person.expectText("version 2", "the package should be installed", 'Edit · "HANOI"');
  person.follow(inPackage);

  // 2. `solve`, in an editor the browser opens; its answer inspected, and
  // dragged into a form.
  const [solve, solved] = section(2);
  person.press("Listener", "Browser");
  person.press("Browser", "Add Definition");
  person.install("New definition", person.take(solve));
  person.expectText("SOLVE *", "the browser should list solve", "Browser");
  person.follow(solved);
  answers("(length (solve 10))", "1023");
  const moves = solved.exchanges[0].answer;
  person.choose(person.shown("Listener", moves), "Inspect");
  person.expectText("a list of 7", "Inspect should show the list", "Inspector · cons");
  person.press("Inspector · cons", "Close");
  const line = person.editors("Listener").at(-1);
  person.type(line, "(length )");
  person.send("drop", "target", line.id, "source", person.shown("Listener", moves).id, "start", 8);
  if (line.props.text !== `(length '${moves})`) person.fail("the list should be dropped in quoted", line.props.text);
  answers(line.props.text, "7");

  // 3 to 6. The rest of the program, and what the listener is asked on the way.
  for (const n of [3, 4, 5, 6]) person.followAll(section(n));
  // The page names a key held with modifiers as the world does, in one order
  // (#243): keyName against %page-key-name, for every set of the four.
  {
    const { keyName } = await import("../crates/quokka-wasm/www/renderer.js");
    const sets = [...Array(16).keys()].map((m) => ["control", "alt", "shift", "meta"].filter((_, i) => m & (1 << i)));
    const page = sets.map((set) => keyName({
      ctrlKey: set.includes("control"), altKey: set.includes("alt"),
      shiftKey: set.includes("shift"), metaKey: set.includes("meta"), key: "s", code: "KeyS",
    }));
    const keys = sets.map((set) => `(${[...set.map((m) => `:${m}`), ":s"].join(" ")})`).join(" ");
    answers(`(mapcar #'quokka::%page-key-name '(${keys}))`, `(${page.map((n) => JSON.stringify(n)).join(" ")})`);
  }

  // 7. The tile opens with the focus, at move 0.
  person.followAll(section(7));
  const tile = person.tile("Tower of Hanoi");
  if (person.screen.focus !== tile) person.fail("the new tile should have the focus");
  person.expectText("== {-Back-} {Forward} {Zoom} {Split} {Close}", "Back should not apply yet", "Tower of Hanoi");
  puzzle(0, "1 2 3 4 |  | ", "the puzzle should open at the start");
  // Fifteen presses take every disk across; a sixteenth does nothing.
  for (let i = 0; i < 16; i++) person.key(tile, "ArrowRight");
  puzzle(15, " |  | 1 2 3 4", "fifteen moves should solve it");
  person.expectText("{Back} {-Forward-}", "Forward should not apply at the end", "Tower of Hanoi");
  // 6, once there is a tile: a command that does not apply says why, and the
  // same commands are in the tile's menu.
  person.command("Step Forward");
  person.expectText("Step Forward does not apply now: (< (CURRENT-STEP V) (LAST-STEP V)) is false.",
                    "the command line should say why");
  person.choose(tile, "Back");
  for (let i = 0; i < 6; i++) person.press("Tower of Hanoi", "Back");
  puzzle(8, " | 1 2 3 | 4", "at move 8 the largest disk is home");
  // 5, the same: a disk is a presentation of its number.
  person.choose(disks().find((d) => d.disk === 3).node, "Inspect");
  person.expect("Inspector · fixnum", "== Inspector · fixnum == {-Back-} {-Edit-} {Zoom} {Split} {Close}\n3\na fixnum\n",
                "Inspect on the third disk");
  person.press("Inspector · fixnum", "Close");
  // Zoom fills the screen and gives it back as it was.
  const before = person.screen.dump();
  person.press("Tower of Hanoi", "Zoom");
  if (person.tile("Listener") || person.tile("Browser")) person.fail("zoomed, the tile should fill the screen");
  person.press("Tower of Hanoi", "Zoom");
  if (person.screen.dump() !== before) person.fail("unzoomed, the screen should be as it was");

  // 8. draw-disk changed in its editor; the tile redraws at once, at the same
  // step, the disks shaded by size.
  const inks = () => disks().map((d) => d.ink).sort();
  const coloured = inks();
  const shaded = ["teal-100", "teal-25", "teal-50", "teal-75"];
  person.select(person.shown("Browser", "DRAW-DISK"));
  person.press("Browser", "Edit");
  const text = person.editors("Edit · DRAW-DISK")[0].props.text;
  const old = ":ink (nth (mod (1- disk) 6) *disk-inks*)";
  if (!text.includes(old)) person.fail("draw-disk should be in the editor", text);
  person.install("Edit · DRAW-DISK", text.replace(old, () => person.take(section(8)[0])));
  puzzle(8, " | 1 2 3 | 4", "the tile should stay at its step");
  if (!same(inks(), shaded)) person.fail("the disks should be shaded by size", inks().join(" "));

  // 9. Committed; a later change rolled back; started as an application, and
  // exported.
  const [history, commit, system, start, exportPage] = section(9);
  person.expectText("DRAW-DISK *", "the browser should mark what is not committed", "Browser");
  person.follow(history);
  person.expectText("draw-disk", "the history should list what changed", "History of hanoi");
  person.follow(commit);
  person.expectText("Tower of Hanoi, first version", "the commit should be listed", "History of hanoi");
  person.expectText("Nothing has changed since the last commit.", "all should be committed", "History of hanoi");
  if (person.text("Browser").includes("DRAW-DISK *")) person.fail("the asterisks should go", person.text("Browser"));
  person.enter(text);
  if (!same(inks(), coloured)) person.fail("the old draw-disk should be back for now", inks().join(" "));
  person.choose(person.all((n) => n.kind === "presentation"
    && person.screen.dump(n).includes("Tower of Hanoi, first version"), person.at("History of hanoi"))[0], "Roll Back");
  person.expectText("Put back as the commit has it: draw-disk.", "Roll Back should say what it will do");
  person.click(person.all((n) => n.kind === "button" && n.props.label === "Roll Back" && n.parent?.kind === "dialog")[0]);
  if (!same(inks(), shaded)) person.fail("the commit's draw-disk should be back", inks().join(" "));
  person.follow(system);
  person.follow(start);
  person.expectText("move 0 of 15", "the application should open the puzzle", "Tower of Hanoi");
  if (person.tile("Listener")) person.fail("the application should have a desktop of its own");
  person.expectText("hanoi", "the strip should name the desktop");
  person.follow(exportPage);
  const page = person.asked.find(([what]) => what === "export-page");
  if (page?.[1] !== "hanoi.html" || page[3]) person.fail("the page should be asked for hanoi.html", print(page ?? []));
  const someone = await exported(page);
  if (!/^== Tower of Hanoi · move 0 of 15 == \{-Back-\} \{Forward\}\n<drawing [^\n]*>\n*$/.test(someone.screen.dump())) {
    someone.fail("the page should show the puzzle, its two buttons and nothing else");
  }
  someone.key(someone.tile("Tower of Hanoi"), "ArrowRight");
  someone.expectText("move 1 of 15", "the page should play");
  person.finished();
  console.log(person.screen.dump());
  console.log("the Tower of Hanoi tutorial was followed as written, in full");
}
{
  const person = new Person(newWorld(), "rolodex", readTutorial("rolodex"));
  const section = (n) => person.section(n);

  // 1 to 6. The package from *New System*, and the program so far: in the
  // order the tutorial has it, so that a card answers as `#<CARD ...>` until
  // section 5 says how one is presented.
  const [newSystem, packages] = section(1);
  person.follow(newSystem);
  person.install('Edit · "ROLODEX"', person.take(packages));
  person.expectText("version 2", "the package should be installed", 'Edit · "ROLODEX"');
  person.enter(person.take(packages, 1));
  for (const n of [2, 3, 4, 5]) person.followAll(section(n));
  const ada = person.enter("(first (store-items *cards*))");
  if (ada !== "Ada Lovelace") person.fail("a card should now be shown by its name", ada);
  for (const n of [6, 7]) person.followAll(section(n));
  // The only warnings are those the tutorial explains: functions used before
  // they are defined, in a command's body and in its `:when` (#341).
  const warnings = person.text("Listener").split("\n").filter((line) => line.startsWith("WARNING"));
  if (!same(warnings, ["EDITING-P", "OPEN-EDITOR", "EDITING-P", "OPEN-EDITOR", "NAME-FREE-P"]
        .map((name) => `WARNING: undefined function: ${name}`))) {
    person.fail("the program should go in with only the warnings the tutorial explains", warnings.join("\n"));
  }

  // 8. The layout beside the listener, the list in its main slot; then the
  // same as an application, on a desktop of its own.
  const [layout, opened, system, start] = section(8);
  person.followAll([layout, opened, system, start]);
  person.expectText("| Ada Lovelace |", "the application should show the list", "Rolodex");
  if (person.tile("Listener")) person.fail("the application should have a desktop of its own");
  person.press(null, "Desktop 1");
  person.follow(start);
  if (person.tile("Listener")) person.fail("asked again, it should show that desktop");
  person.press(null, "Desktop 1");
  if (person.all((n) => n.kind === "button" && n.props.label === "rolodex").length !== 1) person.fail("one desktop for it");

  // 9. The list on the left and an empty slot on the right.
  const list = (bar, search, ...rows) =>
    `== Rolodex == {${bar}} {Zoom} {Split} {Close}\n[${search}]\n${rows.map((row) => `| ${row} |\n`).join("")}`;
  const editor = (title, save, ...rows) =>
    `== ${title} == {${save}} {Cancel} {Zoom} {Split} {Close}\n${rows.map((row) => `| ${row} |\n`).join("")}`;
  const nothing = "== Detail == {Zoom} {Split} {-Close-}\nNothing open";
  person.expect("Rolodex", list("New card", "", "Ada Lovelace | 020 7946 0018 | {Edit}{Delete}",
                                "John McCarthy | 650 723 2273 | {Edit}{Delete}"), "both cards");
  person.expect("Detail", nothing, "the editor's slot should be empty");
  // Searching narrows the list as you type.
  person.type(person.editors("Rolodex")[0], "mc");
  person.expect("Rolodex", list("New card", "mc", "John McCarthy | 650 723 2273 | {Edit}{Delete}"),
                "mc should leave only John McCarthy");
  // Edit opens the editor on the right; New card and Edit stop applying.
  person.press("Rolodex", "Edit");
  person.expect("Rolodex", list("-New card-", "mc", "John McCarthy | 650 723 2273 | {-Edit-}{Delete}"),
                "with a card open, New card and Edit should not apply");
  person.expect("Edit John McCarthy", editor("Edit John McCarthy", "Save", "Name | [John McCarthy]",
    "Phone | [650 723 2273]", "Email | []", "Notes | []"), "the editor should open on his card");
  // A letter in the phone number: the field complains, Save stops applying.
  const phone = () => person.editors("Edit John McCarthy")[1];
  person.type(phone(), "650 723 227x");
  person.expect("Edit John McCarthy", editor("Edit John McCarthy", "-Save-", "Name | [John McCarthy]",
    "Phone | [650 723 227x]!A phone number is digits, spaces and + - ( ).", "Email | []", "Notes | []"),
    "a letter in the phone number should be refused");
  // Fixed, and Return saves: the list shows the new number, the slot is empty.
  person.type(phone(), "650 723 2274", "Enter");
  person.expect("Rolodex", list("New card", "mc", "John McCarthy | 650 723 2274 | {Edit}{Delete}"),
                "Return should save the card");
  person.expect("Detail", nothing, "a saved card's editor should close");
  // n opens an empty editor, and so does New card; Escape and Cancel close it.
  person.type(person.editors("Rolodex")[0], "");
  const empty = editor("New card", "Save", "Name | []", "Phone | []", "Email | []", "Notes | []");
  person.key(person.tile("Rolodex"), "n");
  person.expect("New card", empty, "n should open the editor on a new card");
  person.press("New card", "Cancel");
  person.expect("Detail", nothing, "Cancel should close it");
  person.press("Rolodex", "New card");
  person.expect("New card", empty, "New card should open the editor");
  person.key(person.editors("New card")[0], "Escape");
  person.expect("Detail", nothing, "Escape should close it");
  // Delete asks first, with the command's :confirm text.
  person.press("Rolodex", "Delete");
  person.expectText("?? Delete Ada Lovelace? {Delete} {Cancel}", "Delete should ask first", "Rolodex");
  person.click(person.all((n) => n.kind === "button" && n.props.label === "Delete" && n.parent?.kind === "dialog")[0]);
  person.expect("Rolodex", list("New card", "", "John McCarthy | 650 723 2274 | {Edit}{Delete}"),
                "the card should be gone once the question is answered");

  // 10. A slot added while the Rolodex runs: every card is the same object
  // with a new slot, and the editor shows the new field.
  person.followAll(section(10));
  person.press("Rolodex", "Edit");
  person.expect("Edit John McCarthy", editor("Edit John McCarthy", "Save", "Name | [John McCarthy]",
    "Phone | [650 723 2274]", "Email | []", "Birthday | []", "Notes | []"), "the editor should show the new field");
  person.press("Edit John McCarthy", "Cancel");

  // 11. Committed, kept and given away. The page says first that it keeps
  // the world, as it does when it opens one.
  person.send("save-points", "kept", kw("t"), "points", []);
  const [history, commit, savePoint, exportPage, exportSystem] = section(11);
  person.follow(history);
  person.follow(commit);
  person.expectText("Rolodex, first version", "the commit should be listed", "History of rolodex");
  person.follow(savePoint);
  const kept = person.asked.find(([what]) => what === "save-point");
  if (kept?.[1] !== "Before the import") person.fail("the page should be asked for a save point", print(kept ?? []));
  // Marked to go with its value, the store still goes without its cards: it
  // is private. Unmarked, only its `defvar` would go, and the look for a
  // card below would find none whatever `:private` did.
  person.enter("(save-with-value *cards*)");
  person.follow(exportPage);
  const page = person.asked.find(([what]) => what === "export-page");
  if (page?.[1] !== "rolodex.html") person.fail("the page should be asked for rolodex.html");
  const someone = await exported(page);
  if (!/^== Rolodex == \{New card\}\n\[\]\nNo card matches ""\./.test(someone.text("Rolodex"))) {
    someone.fail("someone should get the list, and an empty Rolodex");
  }
  someone.press("Rolodex", "New card");
  if (someone.editors("New card").length !== 5) someone.fail("the editor should have its five fields");
  // The program's text: one archive, whose files are stored in it as they
  // are, so their text can be looked for in its bytes.
  const archiveOf = () => {
    const saved = person.asked.findLast(([what]) => what === "download");
    return saved && { name: saved[1], text: new TextDecoder().decode(saved[2]) };
  };
  person.follow(exportSystem);
  const archive = archiveOf();
  if (archive?.name !== "rolodex.zip") person.fail("the export should be saved as rolodex.zip");
  for (const text of ["rolodex/system.lisp", "rolodex/values.lisp", "(define-viewer card-editor", "(define-command (save-card",
                      "(define-layout rolodex-layout", ":private t"]) {
    if (!archive.text.includes(text)) person.fail(`the exported files should hold ${text}`, archive.text);
  }
  if (print(page).includes("McCarthy") || archive.text.includes("McCarthy")) person.fail("a private card left its world");
  // 2's promise: kept in a variable of its own, the same card stops the export.
  person.asked = [];
  person.enter("(defvar *recent* (list 1 2 *john*))");
  person.enter("(save-with-value *recent*)");
  person.follow(exportSystem);
  person.expectText("*RECENT* → element 2 →", "an export that reaches a private card should say how");
  if (archiveOf()) person.fail("an export that reaches a private card should stop");
  person.finished();
  console.log(person.screen.dump());
  console.log("the Rolodex tutorial was followed as written, in full");
}
