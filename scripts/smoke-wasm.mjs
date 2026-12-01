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
const want = `== Listener == {-Zoom-} {Split} {-Close-}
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

Command: []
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

// The Tower of Hanoi tutorial (phase 5's gate, #199, as far as it is
// built): its code typed into the listener, the viewer opened beside it,
// and the right arrow pressed eight times at the tile, which has the focus.
const hanoi = new Quokka(new Uint8Array(readFileSync(new URL("world.qi", www))));
const screen5 = new Model();
const settle5 = () => {
  let slices = 0;
  while (hanoi.run(20000)) {
    if (++slices > 100000) throw new Error("the environment did not settle");
  }
  screen5.applyText(hanoi.take_messages());
};
const enter5 = (text) => {
  const id = screen5.focus.id;
  screen5.nodes.get(id).props.text = text;
  hanoi.post_event(editEvent(id, text, text.length, text.length));
  hanoi.post_event(print([kw("key"), kw("target"), id, kw("key"), "Enter", kw("code"), "Enter",
                          kw("modifiers"), [], kw("start"), text.length, kw("end"), text.length]));
  settle5();
};
hanoi.start("%RUN-ENVIRONMENT");
settle5();
enter5(readFileSync(new URL("../tests/tutorials/tower-of-hanoi.lisp", import.meta.url), "utf8"));
enter5("(open-viewer 'hanoi-viewer :disks 4)");
const tile = screen5.focus;
if (!tile || tile.kind !== "tile") {
  console.error("the new tile should have the focus");
  process.exit(1);
}
for (let i = 0; i < 8; i++) {
  hanoi.post_event(print([kw("key"), kw("target"), tile.id, kw("key"), "ArrowRight",
                          kw("code"), "ArrowRight", kw("modifiers"), []]));
  settle5();
}
const puzzle = screen5.dump(tile);
console.log(puzzle);
const wantPuzzle = `== Tower of Hanoi · move 8 of 15 == {Back} {Forward} {Zoom} {Split} {Close}
<drawing 300x180: rectangle rectangle rectangle rectangle rectangle rectangle rectangle rectangle>
`;
if (puzzle !== wantPuzzle) {
  console.error(`the puzzle should have read:\n${wantPuzzle}`);
  process.exit(1);
}
console.log("the Tower of Hanoi opened beside the listener and stepped to move 8");
