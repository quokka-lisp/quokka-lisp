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
const { Model, editEvent } = await import("../crates/quokka-wasm/www/renderer.js");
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
  const good = '((:reset (:tile 1 nil (:viewer 2 nil (:text 3 nil "kept"))) :protocol 2))';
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
  env.post_event(editEvent(id, text, text.length, text.length));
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
env.post_event(editEvent(input, "(mapc", 5, 5));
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

// The Tower of Hanoi tutorial, phase 5's gate (#210): its code typed into
// the listener form by form, as a person follows it, and each thing the
// tutorial says the screen does, checked on the screen as text. Systems,
// the history viewer and export are phase 7's; in phase 5 the package is
// made at the listener and entered with `in-package`.
const hanoi = new Quokka(new Uint8Array(readFileSync(new URL("world.qi", www))));
const screen5 = new Model();
const settle5 = () => {
  let slices = 0;
  while (hanoi.run(20000)) {
    if (++slices > 100000) throw new Error("the environment did not settle");
  }
  screen5.applyText(hanoi.take_messages());
};
const typeInto = (id, text, modifiers = []) => {
  screen5.nodes.get(id).props.text = text;
  hanoi.post_event(editEvent(id, text, text.length, text.length));
  hanoi.post_event(print([kw("key"), kw("target"), id, kw("key"), "Enter", kw("code"), "Enter",
                          kw("modifiers"), modifiers.map(kw), kw("start"), text.length,
                          kw("end"), text.length]));
  settle5();
};
const failGate = (what, shown) => {
  console.error(`the tutorial: ${what}\n${shown}`);
  process.exit(1);
};
const editors = () => [...screen5.nodes.values()].filter((n) => n.kind === "editor");
// The listener's input: the last editor that is not the command line's.
const listenerInput = () => editors().filter((n) => !same(n.props.keys, ["Enter", "Escape"])).at(-1);
const commandLine = () => editors().find((n) => same(n.props.keys, ["Enter", "Escape"]));
const enterForm = (text) => typeInto(listenerInput().id, text);
// What the listener showed for TEXT: the line after its prompt and form.
const answer = (text) => {
  enterForm(text);
  const lines = screen5.dump().split("\n");
  const at = lines.lastIndexOf(`HANOI> [${text}]`);
  return at < 0 ? null : lines[at + 1];
};
// The tutorial's tile, found by its title: every tile has keys since F6
// moves between them (#241).
const tileNode = () => [...screen5.nodes.values()].find((n) => n.kind === "tile"
  && screen5.dump(n).includes("== Tower of Hanoi"));
const button = (label) => {
  const find = (n) => n.kind === "button" && n.props.label === label ? n
    : n.children.map(find).find(Boolean);
  return find(tileNode());
};
const press = (key) => {
  hanoi.post_event(print([kw("key"), kw("target"), tileNode().id, kw("key"), key,
                          kw("code"), key, kw("modifiers"), []]));
  settle5();
};
const click = (node) => {
  hanoi.post_event(print([kw("click"), kw("target"), node.id]));
  settle5();
};
// The pegs as the picture shows them, each disk's number worked out from
// its width (the tutorial's half width is 10 + 34 × disk/n) and each peg's
// disks listed top first: "4 | 1 2 | 3".
const pegs = (n = 4) => {
  const disks = [[], [], []];
  const walk = (node) => {
    if (node.kind === "presentation") {
      const rect = node.children[0].props;
      const disk = Math.round((rect.width / 2 - 10) * n / 34);
      const peg = Math.round((rect.x + rect.width / 2 - 55) / 95);
      disks[peg].push([rect.y, disk]);
    } else node.children.forEach(walk);
  };
  walk(tileNode());
  return disks.map((d) => d.sort((a, b) => a[0] - b[0]).map((x) => x[1]).join(" ")).join(" | ");
};

hanoi.start("%RUN-ENVIRONMENT");
settle5();
// Sections 1 to 6: every form of the program, one entry each. The forms
// are the tutorial's, kept in the test file a blank line apart.
const program = readFileSync(new URL("../tests/tutorials/tower-of-hanoi.lisp", import.meta.url), "utf8")
  .split(/\n\s*\n/).map((form) => form.trim()).filter((form) => form && !form.startsWith(";"));
for (const form of program) enterForm(form);
if (!screen5.dump().includes("HANOI> []")) failGate("the prompt should be HANOI>", screen5.dump());
const checkAnswer = (text, wanted) => {
  const got = answer(text);
  if (got !== wanted) failGate(`${text} should have answered ${wanted}, not ${got}`, screen5.dump());
  console.log(`HANOI> ${text}\n${got}`);
};
checkAnswer("(solve 3)", "((0 . 2) (0 . 1) (2 . 1) (0 . 2) (1 . 0) (1 . 2) (0 . 2))");
checkAnswer("(length (solve 10))", "1023");
checkAnswer("(car (last (positions 3)))", "#(NIL NIL (1 2 3))");
checkAnswer("(macroexpand-1 '(define-viewer hanoi-viewer () ((disks :initform 4)) (:minimum-size 320 220)))",
  "(PROGN (DEFCLASS HANOI-VIEWER (VIEWER) ((DISKS :INITFORM 4))) (DEFMETHOD VIEWER-MINIMUM-SIZE ((V HANOI-VIEWER)) (VALUES 320 220)) (QUOTE HANOI-VIEWER))");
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
  checkAnswer(`(mapcar #'quokka::%page-key-name '(${keys}))`, `(${page.map((n) => JSON.stringify(n)).join(" ")})`);
}
// Section 7: the tile opens beside the listener, with the focus, at move 0.
checkAnswer("(open-viewer 'hanoi-viewer :disks 4)", "#<HANOI-VIEWER Tower of Hanoi · move 0 of 15>");
if (screen5.focus !== tileNode()) failGate("the new tile should have the focus", screen5.dump());
const opened = screen5.dump(tileNode());
if (!opened.startsWith("== Tower of Hanoi · move 0 of 15 == {-Back-} {Forward} {Zoom} {Split} {Close}")
    || pegs() !== "1 2 3 4 |  | ") {
  failGate("the puzzle should open at move 0 with Back not applying", `${opened}${pegs()}`);
}
// Fifteen presses take every disk across; a sixteenth does nothing.
for (let i = 0; i < 16; i++) press("ArrowRight");
const solved = screen5.dump(tileNode());
if (!solved.startsWith("== Tower of Hanoi · move 15 of 15 == {Back} {-Forward-}") || pegs() !== " |  | 1 2 3 4") {
  failGate("fifteen moves should solve it, and Forward then not apply", `${solved}${pegs()}`);
}
// Section 6: typing Step Forward says why it does not apply.
typeInto(commandLine().id, "Step Forward");
if (!screen5.dump().includes("Step Forward does not apply now: (< (CURRENT-STEP V) (LAST-STEP V)) is false.")) {
  failGate("Step Forward at the last move should say why it does not apply", screen5.dump());
}
// Back seven times, by its button: move 8, the largest disk home.
for (let i = 0; i < 7; i++) click(button("Back"));
if (pegs() !== " | 1 2 3 | 4") failGate("move 8 should have three disks on the middle peg", pegs());
// Zoom fills the screen and gives it back as it was.
const before = screen5.dump();
click(button("Zoom"));
if (screen5.dump().includes("CL-USER>") || screen5.dump().includes("HANOI> [")) {
  failGate("zoomed, the tile should fill the screen", screen5.dump());
}
click(button("Zoom"));
if (screen5.dump() !== before) failGate("unzoomed, the screen should be as it was", screen5.dump());
// Section 8: draw-disk changed in the listener; the tile redraws at once,
// at the same step, the disks shaded by size.
enterForm(`(defun draw-disk (stream disk n x level)
  (let ((half-width (+ 10 (* 34 (/ disk n))))
        (bottom (- 160 (* level 14))))
    (with-output-as-presentation (stream disk 'disk)
      (draw-rectangle* (- x half-width) (- bottom 12) (+ x half-width) bottom
                       :ink (shade +teal+ (/ disk n))
                       :corner-radius 3))))`);
const inks = [];
const collect = (node) => {
  if (node.kind === "presentation") inks.push(node.children[0].props.ink.name);
  node.children.forEach(collect);
};
collect(tileNode());
if (!screen5.dump(tileNode()).startsWith("== Tower of Hanoi · move 8 of 15 ==") || pegs() !== " | 1 2 3 | 4"
    || !same(inks.sort(), ["teal-100", "teal-25", "teal-50", "teal-75"])) {
  failGate("draw-disk redefined should redraw the tile at move 8 with shaded disks",
           `${screen5.dump(tileNode())}${pegs()} ${inks}`);
}
console.log(screen5.dump());
console.log("the Tower of Hanoi tutorial ran as written, sections 1 to 8");

// The Rolodex tutorial, phase 6's gate (#297): its code typed into the
// listener form by form, and each thing section 9 says the screen does,
// checked on the screen as text. Systems and export are phase 7's; the
// package is made at the listener, and the layout and the list are opened
// by the two forms section 8 ends with.
const rolodex = new Quokka(new Uint8Array(readFileSync(new URL("world.qi", www))));
const screen6 = new Model();
const settle6 = () => {
  let slices = 0;
  while (rolodex.run(20000)) {
    if (++slices > 100000) throw new Error("the environment did not settle");
  }
  screen6.applyText(rolodex.take_messages());
};
const failRolodex = (what, shown) => {
  console.error(`the Rolodex tutorial: ${what}\n${shown}`);
  process.exit(1);
};
const editors6 = () => [...screen6.nodes.values()].filter((n) => n.kind === "editor");
// The listener's input: the last editor in the listener's tile, which is
// the debugger's prompt while it is open. The Rolodex's fields are editors
// too, in tiles of their own.
const inside6 = (outer, node) => { for (let n = node; n; n = n.parent) if (n === outer) return true; return false; };
const input6 = () => editors6().filter((n) => inside6(tile6("Listener"), n)).at(-1);
const commandLine6 = () => editors6().find((n) => same(n.props.keys, ["Enter", "Escape"]));
const type6 = (id, text, key = "Enter") => {
  screen6.nodes.get(id).props.text = text;
  rolodex.post_event(editEvent(id, text, text.length, text.length));
  if (key) {
    rolodex.post_event(print([kw("key"), kw("target"), id, kw("key"), key, kw("code"), key,
                              kw("modifiers"), [], kw("start"), text.length, kw("end"), text.length]));
  }
  settle6();
};
const enter6 = (text) => type6(input6().id, text);
// What the listener showed for TEXT: everything after its prompt and form,
// up to the next prompt.
const answer6 = (text) => {
  enter6(text);
  const shown = screen6.dump();
  // After whichever prompt: `ROLODEX> ` or the debugger's `0] `.
  const form = `> [${text}]\n`.replace(/^> /, text === "0" ? "] " : "> ");
  const at = shown.lastIndexOf(form);
  if (at < 0) return null;
  const rest = shown.slice(at + form.length);
  const next = rest.search(/^(ROLODEX|\d+)\] |^ROLODEX> /m);
  return (next < 0 ? rest : rest.slice(0, next)).trimEnd();
};
const tile6 = (title) => [...screen6.nodes.values()].find((n) => n.kind === "tile"
  && screen6.dump(n).startsWith(`== ${title}`));
const button6 = (within, label) => {
  const find = (n) => n.kind === "button" && n.props.label === label ? n
    : n.children.map(find).find(Boolean);
  return find(within);
};
const click6 = (node) => {
  rolodex.post_event(print([kw("click"), kw("target"), node.id]));
  settle6();
};

rolodex.start("%RUN-ENVIRONMENT");
settle6();
const rolodexProgram = readFileSync(new URL("../tests/tutorials/rolodex.lisp", import.meta.url), "utf8")
  .split(/\n\s*\n/).map((form) => form.trim()).filter((form) => form && !form.startsWith(";"));
for (const form of rolodexProgram) enter6(form);
// The program goes in without an error, and the only warnings are the
// five the tutorial explains: functions used before they are defined, in
// a command's body and in its `:when` (#341).
const warnings6 = screen6.dump().split("\n").filter((line) => line.startsWith("WARNING"));
if (screen6.dump().includes("debugger invoked")
    || !same(warnings6, ["WARNING: undefined function: EDITING-P", "WARNING: undefined function: OPEN-EDITOR",
                         "WARNING: undefined function: EDITING-P", "WARNING: undefined function: OPEN-EDITOR",
                         "WARNING: undefined function: NAME-FREE-P"])) {
  failRolodex("the program should go in with only the five warnings the tutorial explains", screen6.dump());
}
const check6 = (text, wanted) => {
  const got = answer6(text);
  if (got !== wanted) failRolodex(`${text} should have answered ${wanted}, not ${got}`, screen6.dump());
};
const want6 = (title, wanted, what) => {
  const got = tile6(title) ? screen6.dump(tile6(title)) : null;
  if (got !== wanted) failRolodex(`${what}: the tile ${title} should read\n${wanted}`, got ?? screen6.dump());
};
// Sections 2 to 4 at the listener. A card is shown by its type's `present`
// method as a value, and by `print-object` inside a list.
check6(`(store-add *cards* (make-instance 'card :name "Ada Lovelace"
                                   :phone "020 7946 0018"))`, "Ada Lovelace");
check6(`(store-add *cards* (make-instance 'card :name "John McCarthy"
                                   :phone "650 723 2273"))`, "John McCarthy");
check6("(store-items *cards*)", "(#<CARD Ada Lovelace> #<CARD John McCarthy>)");
check6(`(with-transaction (*cards*)
  (setf (email (first (store-items *cards*))) "ada@example.org"))`, '"ada@example.org"');
const outside6 = answer6(`(setf (email (first (store-items *cards*))) "ada@lovelace.org")`);
if (!outside6.includes("#<CARD Ada Lovelace> is in the journalled store *CARDS*,\nand was changed outside a transaction.")
    || !outside6.includes("0: [JOURNAL-CHANGE     ] Make this change through the store")
    || !outside6.includes("1: [CHANGE-UNJOURNALLED] Change it anyway, unjournalled")) {
  failRolodex("a write outside a transaction should offer the store's two restarts", outside6);
}
check6("0", '"ada@lovelace.org"');
check6(`(matching-cards "mc")`, "(#<CARD John McCarthy>)");
// Section 8 ends by opening the layout beside the listener and the list in
// its main slot.
check6("(open-layout 'rolodex-layout)", "ROLODEX-LAYOUT");
check6("(open-viewer 'card-list :slot :main)", "#<CARD-LIST Rolodex>");
const fields6 = (title) => editors6().filter((n) => inside6(tile6(title), n));
const press6 = (id, key) => {
  rolodex.post_event(print([kw("key"), kw("target"), id, kw("key"), key, kw("code"), key,
                            kw("modifiers"), [], kw("start"), 0, kw("end"), 0]));
  settle6();
};
// Section 9: the list on the left and an empty slot on the right.
want6("Rolodex", `== Rolodex == {New card} {Zoom} {Split} {Close}
[]
| Ada Lovelace | 020 7946 0018 | {Edit}{Delete} |
| John McCarthy | 650 723 2273 | {Edit}{Delete} |
`, "the list should open with both cards");
want6("Detail", "== Detail == {Zoom} {Split} {-Close-}\nNothing open", "the editor's slot should be empty");
// Searching narrows the list as you type.
type6(fields6("Rolodex")[0].id, "mc", null);
want6("Rolodex", `== Rolodex == {New card} {Zoom} {Split} {Close}
[mc]
| John McCarthy | 650 723 2273 | {Edit}{Delete} |
`, "mc should leave only John McCarthy");
// Edit opens the editor on the right; New card and Edit stop applying.
click6(button6(tile6("Rolodex"), "Edit"));
want6("Rolodex", `== Rolodex == {-New card-} {Zoom} {Split} {Close}
[mc]
| John McCarthy | 650 723 2273 | {-Edit-}{Delete} |
`, "with a card open, New card and Edit should not apply");
want6("Edit John McCarthy", `== Edit John McCarthy == {Save} {Cancel} {Zoom} {Split} {Close}
| Name | [John McCarthy] |
| Phone | [650 723 2273] |
| Email | [] |
| Notes | [] |
`, "the editor should open on his card");
// A letter in the phone number: the field complains, Save stops applying.
const phone6 = () => fields6("Edit John McCarthy")[1];
type6(phone6().id, "650 723 227x", null);
want6("Edit John McCarthy", `== Edit John McCarthy == {-Save-} {Cancel} {Zoom} {Split} {Close}
| Name | [John McCarthy] |
| Phone | [650 723 227x]!A phone number is digits, spaces and + - ( ). |
| Email | [] |
| Notes | [] |
`, "a letter in the phone number should be refused");
// Fixed, and Return saves: the list shows the new number, the slot is empty.
type6(phone6().id, "650 723 2274", "Enter");
want6("Rolodex", `== Rolodex == {New card} {Zoom} {Split} {Close}
[mc]
| John McCarthy | 650 723 2274 | {Edit}{Delete} |
`, "Return should save the card");
want6("Detail", "== Detail == {Zoom} {Split} {-Close-}\nNothing open", "a saved card's editor should close");
// n opens an empty editor; Cancel closes it.
type6(fields6("Rolodex")[0].id, "", null);
press6(tile6("Rolodex").id, "n");
want6("New card", `== New card == {Save} {Cancel} {Zoom} {Split} {Close}
| Name | [] |
| Phone | [] |
| Email | [] |
| Notes | [] |
`, "n should open the editor on a new card");
click6(button6(tile6("New card"), "Cancel"));
// Delete asks first, with the command's :confirm text.
click6(button6(tile6("Rolodex"), "Delete"));
if (!screen6.dump(tile6("Rolodex")).includes("?? Delete Ada Lovelace? {Delete} {Cancel}")) {
  failRolodex("Delete should ask first", screen6.dump(tile6("Rolodex")));
}
click6([...screen6.nodes.values()].find((n) => n.kind === "button" && n.props.label === "Delete"
  && n.parent && n.parent.kind === "dialog"));
want6("Rolodex", `== Rolodex == {New card} {Zoom} {Split} {Close}
[]
| John McCarthy | 650 723 2274 | {Edit}{Delete} |
`, "the card should be gone once the question is answered");
// Section 10: a slot added while the Rolodex runs. Every card is the same
// object with a new slot, and the editor shows the new field.
check6("(defvar *john* (first (store-items *cards*)))", "*JOHN*");
enter6(`(defclass card (private-object)
  ((name  :initarg :name  :accessor name)
   (phone :initarg :phone :initform "" :accessor phone)
   (email :initarg :email :initform "" :accessor email)
   (notes :initarg :notes :initform "" :accessor notes)
   (birthday :initarg :birthday :initform "" :accessor birthday))
  (:metaclass stored-class))`);
enter6(`(defmethod initialize-instance :after ((e card-editor) &key)
  (let ((card (edited-card e)))
    (setf (draft e)
          (if card
              (list :name (name card) :phone (phone card)
                    :email (email card) :notes (notes card)
                    :birthday (birthday card))
              (list :name "" :phone "" :email "" :notes "" :birthday "")))))`);
enter6(`(defmethod display-viewer ((e card-editor) stream)
  (accepting-values (stream)
    (text-field stream (getf (draft e) :name)  :label "Name"  :type 'name-text
                :check (lambda (name) (name-free-p name (edited-card e))))
    (text-field stream (getf (draft e) :phone) :label "Phone" :type 'phone-number)
    (text-field stream (getf (draft e) :email) :label "Email" :type 'email-address)
    (text-field stream (getf (draft e) :birthday) :label "Birthday")
    (text-field stream (getf (draft e) :notes) :label "Notes" :type 'paragraph)))`);
check6("(list (eq *john* (first (store-items *cards*))) (birthday *john*) (phone *john*))",
       '(T "" "650 723 2274")');
click6(button6(tile6("Rolodex"), "Edit"));
want6("Edit John McCarthy", `== Edit John McCarthy == {Save} {Cancel} {Zoom} {Split} {Close}
| Name | [John McCarthy] |
| Phone | [650 723 2274] |
| Email | [] |
| Birthday | [] |
| Notes | [] |
`, "the editor should show the new field");
console.log(screen6.dump());
console.log("the Rolodex tutorial ran as written, sections 2 to 10");
// Section 11: the program given away and the cards kept (#329). The page is
// asked to save one archive; its files are stored in it as they are, so
// their text can be looked for in its bytes.
let saved6 = null;
screen6.observer = (kind, name, contents) => { if (kind === "download") saved6 = { name, contents }; };
enter6(`(define-system :rolodex (:packages :rolodex) (:main-view rolodex)
  (:layout rolodex-layout))`);
enter6("(save-with-value *cards*)");
type6(commandLine6().id, "Export System rolodex");
const archive6 = saved6 && new TextDecoder().decode(saved6.contents);
if (saved6?.name !== "rolodex.zip") failRolodex("the export should be saved as rolodex.zip", screen6.dump());
for (const text of ["rolodex/system.lisp", "(define-viewer card-editor", "(define-command (save-card",
                    "(define-layout rolodex-layout", ":private t"]) {
  if (!archive6.includes(text)) failRolodex(`the exported files should hold ${text}`, archive6);
}
if (archive6.includes("McCarthy")) failRolodex("a private card left its world", archive6);
// Kept in a variable of its own, the same card stops the export.
saved6 = null;
enter6("(defvar *recent* (list 1 2 *john*))");
enter6("(save-with-value *recent*)");
type6(commandLine6().id, "Export System rolodex");
if (saved6 || !screen6.dump().includes("*RECENT* → element 2 →")) {
  failRolodex("an export that reaches a private card should stop and say how", screen6.dump());
}
console.log("the Rolodex was exported as files, and its cards stayed");
