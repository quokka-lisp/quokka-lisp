// An application exported as a web page (#329): the two tutorials' programs,
// each made a page as the browser makes one (www/export-page.js), and what a
// person who opens it would see, drawn as text by the renderer's model. The
// pages are left in target/pages/, where scripts/smoke-browser.sh opens them
// from the disk in a real browser.
//
//   wasm-pack build crates/quokka-wasm --target web --out-dir www/pkg
//   cargo run --release -p quokka -- build crates/quokka-wasm/www/world.qi
//   cargo run --release -p quokka -- build --application crates/quokka-wasm/www/application.qi
//   node scripts/export-page-test.mjs
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { initSync, Quokka } from "../crates/quokka-wasm/www/pkg/quokka_wasm.js";
import { SCRIPTS, bundle, installed, pageOf } from "../crates/quokka-wasm/www/export-page.js";
import { Model } from "../crates/quokka-wasm/www/renderer.js";
import { print, kw, readAll } from "../crates/quokka-wasm/www/sexp.js";
import { programOf, readTutorial } from "./tutorials.mjs";

const www = new URL("../crates/quokka-wasm/www/", import.meta.url);
const read = (path) => new Uint8Array(readFileSync(new URL(path, www)));
const text = (path) => readFileSync(new URL(path, www), "utf8");
const machine = read("pkg/quokka_wasm_bg.wasm");
initSync({ module: machine });

let failed = false;
function check(what, ok, shown = "") {
  if (!ok) { failed = true; console.error(`FAILED: ${what}\n${shown}`); }
}
const worldOf = async (...given) => (await installed(Quokka, ...given)).world;
const pause = async (ms) => { if (ms) await new Promise((resume) => setTimeout(resume, ms)); };

// What a form given to VM prints.
const ask = (vm, form) => {
  vm.submit(form);
  while (vm.run(500_000));
  return vm.take_output();
};

// The files *Export System* writes of a tutorial's program, taken from
// SECTIONS of its text, with MORE typed after it.
function filesOf(tutorial, name, sections, more = "") {
  const vm = new Quokka(read("world.qi"));
  ask(vm, programOf(readTutorial(tutorial), sections).join("\n"));
  ask(vm, `(in-package :${name}) ${more}`);
  const files = readAll(ask(vm, `(quokka::%export-files :${name})`)).pop();
  check(`${name}: its files`, Array.isArray(files) && files[0][0] === `${name}/system.lisp`, print(files));
  return files;
}

// A page's world, running, with its screen.
function opened(world) {
  const vm = new Quokka(world);
  const said = [];
  const screen = new Model((...change) => { if (change[0] === "host") said.push(change.slice(1)); });
  const settle = () => {
    while (vm.run(500_000));
    screen.applyText(vm.take_messages());
    return screen.dump();
  };
  vm.start("%RUN-ENVIRONMENT");
  settle();
  return { vm, screen, said, settle };
}
const key = (page, name) => {
  const tile = [...page.screen.nodes.values()].find((n) => n.kind === "tile");
  page.vm.post_event(print([kw("key"), kw("target"), tile.id, kw("key"), name, kw("code"), name,
                            kw("modifiers"), []]));
  return page.settle();
};

const style = /<style>([\s\S]*?)<\/style>/.exec(text("index.html"))[1];
const sources = SCRIPTS.map((path) => [path, text(path)]);
mkdirSync(new URL("../target/pages/", import.meta.url), { recursive: true });
async function write(file, title, open, world) {
  const page = await pageOf({ title, id: title, open, style, sources, machine, world });
  writeFileSync(new URL(`../target/pages/${file}`, import.meta.url), page);
  console.log(`target/pages/${file}: ${(page.length / 1048576).toFixed(1)} MB`);
}

// The scripts as one, which a JavaScript engine must at least accept.
new Function(`return async () => {${bundle(sources).replace(/import\.meta/g, "({})")}}`);

// The Tower of Hanoi, locked: the puzzle and its two buttons, and nothing of
// the environment around them.
const hanoi = filesOf("tower-of-hanoi", "hanoi", [1, 2, 3, 4, 5, 6, 9]);
const locked = await worldOf( read("application.qi"), "hanoi", hanoi, pause);
let page = opened(locked);
let shown = page.screen.dump();
check("the puzzle is all there is", /^== Tower of Hanoi[^\n]*== \{?-?[^\n]*Back[^\n]*Forward[^\n]*\n/.test(shown), shown);
check("no other button", !/Close|Split|Zoom|Desktop/.test(shown), shown);
const moved = key(page, "ArrowRight");
check("a key plays it", moved !== shown, moved);
await write("hanoi.html", "hanoi", false, locked);

// Open: the same, on a desktop of its own in the whole environment.
const openWorld = await worldOf( read("world.qi"), "hanoi", hanoi, pause);
page = opened(openWorld);
shown = page.screen.dump();
check("an open page has the desktops", /Desktop 1/.test(shown) && /Tower of Hanoi/.test(shown), shown);
await write("hanoi-open.html", "hanoi", true, openWorld);

// The Rolodex: its layout, and none of its cards, though it holds one and
// the variable is marked to go with its value.
const rolodex = filesOf("rolodex", "rolodex", [1, 2, 3, 4, 5, 6, 7, 8],
  '(store-add *cards* (make-instance (quote card) :name "John McCarthy")) (save-with-value *cards*)');
check("the cards' store goes with its value", rolodex.some(([name]) => name === "rolodex/values.lisp"));
const cards = await worldOf( read("application.qi"), "rolodex", rolodex, pause);
page = opened(cards);
check("an empty Rolodex", /Rolodex/.test(page.screen.dump()) && !/McCarthy/.test(page.screen.dump()),
      page.screen.dump());
check("no card is in the world", !new TextDecoder("latin1").decode(cards).includes("McCarthy"));
await write("rolodex.html", "rolodex", false, cards);

// A program that fails: once as it is loaded, which stops the export and
// says why, and once as it runs, which stops the application.
const small = (body) => [
  ["small/system.lisp", '(defpackage :small (:use :common-lisp :quokka-ui)) (load "small/small.lisp")'],
  ["small/small.lisp", `(in-package :small)
(define-viewer small-viewer () () (:title "Small"))
(defmethod display-viewer ((v small-viewer) stream) (format stream "a small one"))
(define-system :small (:packages :small) (:main-view small-viewer))
${body}`],
];
const refused = await worldOf( read("application.qi"), "small",
                                small("(borrowed-from-scratch 1)"), pause)
  .then(() => "it loaded", (error) => error.message);
check("what does not load says why", /BORROWED-FROM-SCRATCH/i.test(refused), refused);

// A program may sleep as it loads; one that never ends is given up.
const loading = (body, limit) =>
  worldOf(read("application.qi"), "small", small(body), pause, limit)
    .then(() => "it loaded", (error) => error.message);
for (const [body, limit, wanted] of [
  ["(sleep 0.2)", undefined, "it loaded"],
  ["(loop)", 1000, "it had not finished loading after 1 seconds"],
]) {
  const outcome = await loading(body, limit);
  check(`loading ${body}`, outcome === wanted, outcome);
}

const failing = await worldOf( read("application.qi"), "small", small(
  '(define-command (fail-now :applies-to small-viewer :keys (#\\f) :bar t) (v) (inner (list v "secret")))' +
  '(defun inner (x) (error "no such card: ~D" (length x)))'), pause);
page = opened(failing);
key(page, "f");
const stopped = page.said.find(([what]) => what === "application-stopped");
check("an error stops the application", stopped?.[1][0] === "no such card: 2", print(page.said.map(String)));
check("its report names the functions, not what they were given",
      /INNER/.test(stopped?.[1][1]) && !/secret/.test(stopped?.[1][1]), stopped?.[1][1]);
await write("failing.html", "small", false, failing);
const thread = await worldOf( read("application.qi"), "small", small(
  '(defmethod viewer-restarted ((v small-viewer))' +
  ' (quokka-thread:make-thread (lambda () (error "gone")) :name "worker"))'), pause);
page = opened(thread);
page.settle();
check("so does one in a thread", page.said.some(([what, args]) =>
  what === "application-stopped" && args[0] === "gone" && /the thread worker/.test(args[1])),
  JSON.stringify(page.said));

// One that cannot make its main view ends, and leaves why behind it.
// A full heap is no `error`, and stops it all the same. Filled by the stack of
// a recursion, it has no room to run a handler in, and it is the command loop
// starting a second time that stops the application.
for (const [body, wanted] of [
  ["(let ((l nil)) (loop (push v l)))", /^out of heap/],
  ["(deep v)", /probably because it ran out of memory/],
]) {
  const full = await worldOf( read("application.qi"), "small", small(
    `(define-command (fill-up :applies-to small-viewer :keys (#\\f) :bar t) (v) ${body})` +
    "(defun deep (x) (cons x (deep x)))"), pause);
  page = opened(full);
  key(page, "f");
  check(`so does a heap filled by ${body}`, page.said.some(([what, args]) =>
    what === "application-stopped" && wanted.test(args[0])), JSON.stringify(page.said));
}

const described = await worldOf( read("application.qi"), "small",
                                  small("(inspect 7)"), pause).then(() => "it loaded", (e) => e.message);
check("inspect is there", described === "it loaded", described);

const unstarted = await worldOf( read("application.qi"), "small", small(
  '(defmethod initialize-instance :after ((v small-viewer) &key) (error "no good"))'), pause);
page = opened(unstarted);
check("a start that fails ends", !page.vm.busy() && /no good/.test(page.vm.take_output()), page.screen.dump());
await write("unstarted.html", "small", false, unstarted);
// The same when the heap fills as it starts; by a recursion, no handler runs,
// and the next start finds a surface half made.
for (const body of ["(make-array 100000000000)", "(deep 1)"]) {
  const world = await worldOf( read("application.qi"), "small", small(
    `(defun deep (x) (cons x (deep x)))
     (defmethod initialize-instance :after ((v small-viewer) &key) ${body})`), pause);
  page = opened(world);
  const stopped = page.said.some(([what]) => what === "application-stopped");
  check(`a start that fills the heap by ${body} ends`, stopped || !page.vm.busy(), page.screen.dump());
}

// Pages of an application that keeps what is entered (#344), for a real
// browser: a version, a newer one, and one that cannot start on the data.
for (const [file, version, check] of [["cards-1.html", 1, ""], ["cards-2.html", 2, ""],
  ["cards-failing.html", 3, '(when (store-items *cards*) (error "too many cards"))']]) {
  const world = await worldOf(read("application.qi"), "cards", [
    ["cards/system.lisp", '(defpackage :cards (:use :common-lisp :quokka-ui :quokka-stores)) (load "cards/cards.lisp")'],
    ["cards/cards.lisp", `(in-package :cards)
(defclass card () ((name :initarg :name :accessor name)) (:metaclass stored-class))
(defvar *cards* (make-store :journalled t :private t))
(define-viewer card-viewer () () (:title "Cards"))
(defmethod display-viewer ((v card-viewer) stream)
  ${check}
  (format stream "cards: ~:[none~;~:*~{~A~^, ~}~] (version ${version})" (mapcar #'name (store-items *cards*))))
(define-command (add-card :applies-to card-viewer :keys (#\\a) :bar t) (v)
  (store-add *cards* (make-instance 'card :name (format nil "card ~D" (+ 1 (length (store-items *cards*)))))))
(define-system :cards (:packages :cards) (:main-view card-viewer))`],
  ], pause);
  await write(file, "cards", false, world);
}

if (failed) process.exit(1);
console.log("the tutorials' programs were exported as web pages, and ran");
