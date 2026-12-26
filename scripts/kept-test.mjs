// What an exported application keeps (#344): the rows a world writes of its
// stores' objects, taken up again by the same world and by worlds made from
// other versions of the program, and the page's half, which writes them.
// The database is a Map here; scripts/smoke-export.mjs uses a real browser's.
//
//   node scripts/kept-test.mjs      (after what export-page-test.mjs needs)
import { readFileSync } from "node:fs";
import { initSync, Quokka } from "../crates/quokka-wasm/www/pkg/quokka_wasm.js";
import { installed } from "../crates/quokka-wasm/www/export-page.js";
import { Kept, entriesOf, entriesText } from "../crates/quokka-wasm/www/kept.js";
import { print, readAll } from "../crates/quokka-wasm/www/sexp.js";

const read = (path) => new Uint8Array(readFileSync(new URL(`../crates/quokka-wasm/www/${path}`, import.meta.url)));
initSync({ module: read("pkg/quokka_wasm_bg.wasm") });
const base = { locked: read("application.qi"), open: read("world.qi") };

let failed = 0;
function check(what, got, wanted) {
  const ok = wanted instanceof RegExp ? wanted.test(got) : got === wanted;
  if (!ok) { failed++; console.error(`FAILED: ${what}\n  got    ${got}\n  wanted ${wanted}`); }
}

// ---- a program and its versions ----------------------------------------------

const program = async (body, { kind = "locked", clauses = "" } = {}) =>
  installed(Quokka, base[kind], "deck", [
    ["deck/system.lisp", '(defpackage :deck (:use :common-lisp :quokka-ui :quokka-stores)) (load "deck/deck.lisp")'],
    ["deck/deck.lisp", `(in-package :deck)
(define-viewer deck-viewer () () (:title "Deck"))
(defmethod display-viewer ((v deck-viewer) stream) (format stream "a deck"))
(define-system :deck (:packages :deck) (:main-view deck-viewer) ${clauses})
${body}`],
  ], async () => {});

const CARD = `(defclass card () ((name :initarg :name :initform nil :accessor name)
                    (friend :initarg :friend :initform nil :accessor friend))
  (:metaclass stored-class))`;
const CARDS = "(defvar *cards* (make-store :journalled t :private t))";
const SETTINGS = (volume) => `(defclass settings () ((volume :initform ${volume} :accessor volume))
  (:metaclass stored-class))
(defvar *saved* (make-store :journalled t :name 'saved))
(defvar *settings* (store-add *saved* (make-instance 'settings)))`;

// A browser: the rows by store and number, as the database has them.
class Browser {
  rows = new Map();
  database() {
    const { rows } = this;
    return {
      rows: [...rows.values()].sort((a, b) => a[1] - b[1]),
      async write(changes) {
        for (const row of changes) rows.set(print(row.slice(0, 2)), row);
        return true;
      },
    };
  }
}

// PROGRAM opened in BROWSER, or in one that keeps nothing. Its forms are run
// where its command loop would run its commands.
async function opened({ world }, browser) {
  const database = browser?.database() ?? null;
  const vm = new Quokka(world);
  vm.set_journal("kept", Kept.entries(database));
  const kept = database && new Kept(database);
  const page = {
    kept,
    async run(form) {
      vm.submit(form);
      while (vm.run(500_000));
      kept?.add(vm.take_journal("kept"));
      await kept?.written();
      return vm.take_output().replace(/\n?\S*> ?$/, "").trim();
    },
    // The answer of FORM, printed.
    async ask(form) {
      const said = await page.run(`(format t "~&=> ~S~%" (handler-case ${form} (error (e) (princ-to-string e))))`);
      return /=> ([\s\S]*?)\n/.exec(said + "\n")?.[1] ?? said;
    },
    // What the world told the page since the last time.
    said: () => page.ask(`(let ((posted (reverse (svref quokka::%posted-thunks 0))))
      (setf (svref quokka::%posted-thunks 0) nil)
      (dolist (entry posted) (funcall (car entry)))
      (remove :kept (quokka::%take-messages) :key #'car :test-not #'eq))`),
  };
  await page.run("(in-package :deck)");
  await page.run("(quokka::%take-up-kept-data)");
  return page;
}
const NAMES = "(mapcar #'name (store-items *cards*))";

// ---- the same version ----------------------------------------------------------

const first = await program(`${CARD}\n${CARDS}\n${SETTINGS(5)}`);
check("its id is the system's name", first.id, "deck");
let browser = new Browser();
let page = await opened(first, browser);
check("nothing to say", await page.said(), "NIL");
await page.run(`(store-add *cards* (make-instance 'card :name "Ada 🦘"))`);
await page.run(`(store-add *cards* (make-instance 'card :name "John" :friend (first (store-items *cards*))))`);
await page.run(`(with-transaction (*cards*)
  (setf (friend (first (store-items *cards*))) (second (store-items *cards*))))`);
await page.run(`(store-add *cards* (make-instance 'card :name '(:stored 1 #(2 "a\\"b\\\\") #\\x 1/3)))`);
await page.run(`(store-add *cards* (make-instance 'card :name "gone"))`);
await page.run(`(store-remove *cards* (fourth (store-items *cards*)))`);
await page.run(`(store-update *saved* *settings*)`);
check("a row for each object the user made, an empty one for the one removed",
      [...browser.rows.values()].map(([, number, text]) => `${number}${/NIL$/.test(text) ? " empty" : ""}`).join(),
      "1000001,1000002,1000003,1000004 empty");

page = await opened(first, browser);
check("the cards are back, in order", await page.ask(NAMES),
      `("Ada 🦘" "John" (:STORED 1 #(2 "a\\"b\\\\") #\\x 1/3))`);
check("two that refer to each other", await page.ask(`(let ((ada (first (store-items *cards*))))
  (list (name (friend ada)) (eq ada (friend (friend ada)))))`), '("John" T)');
check("nothing to undo", await page.ask("(list (store-can-undo-p *cards*) (store-can-undo-p *saved*))"), "(NIL NIL)");
await page.run("(with-transaction (*saved*) (setf (volume *settings*) 9))");
await page.run("(with-transaction (*cards*) (setf (name (first (store-items *cards*))) \"Eve\"))");
await page.run("(store-undo *cards*)");
await page.run("(store-remove *cards* (third (store-items *cards*)))");
await page.run("(store-undo *cards*)");
await page.run(`(ignore-errors (with-transaction (*cards*)
  (setf (name (first (store-items *cards*))) "never") (error "no")))`);
page = await opened(first, browser);
check("an object of the program's own", await page.ask(
  "(list (volume *settings*) (eq *settings* (first (store-items *saved*))) (length (store-items *saved*)))"), "(9 T 1)");
check("what was undone is undone", await page.ask(`(list (length (store-items *cards*)) (subseq (name (first (store-items *cards*))) 0 3))`), '(3 "Ada")');
await page.run(`(defclass best (card) ((score :initform 1 :initarg :score)) (:metaclass stored-class))`);
await page.run(`(with-transaction (*cards*) (change-class (second (store-items *cards*)) 'best :score 7))`);
check("a class changed is in the row", [...browser.rows.values()].map((row) => row[2]).join(), /DECK::BEST[^)]*\)/);

// ---- a newer version -------------------------------------------------------------

browser = new Browser();
page = await opened(first, browser);
await page.run(`(store-add *cards* (make-instance 'card :name "Ada"))`);
await page.run(`(store-add *cards* (make-instance 'card :name "John" :friend (first (store-items *cards*))))`);
// Its stores are made in another order, a card has a slot more and one less,
// and a store has something in it from the start.
const second = await program(`(defvar *new* (make-store :journalled t))
${SETTINGS(7)}
(defclass card () ((name :initarg :name :initform nil :accessor name)
                   (phone :initarg :phone :initform "none" :accessor phone))
  (:metaclass stored-class))
${CARDS}
(store-add *cards* (make-instance 'card :name "Help"))`);
page = await opened(second, browser);
check("a newer version has the data", await page.ask(
  "(mapcar (lambda (c) (list (name c) (phone c))) (store-items *cards*))"),
  '(("Help" "none") ("Ada" "none") ("John" "none"))');
check("and its own settings, since the user never changed them", await page.ask("(volume *settings*)"), "7");
check("with nothing to say", await page.said(), "NIL");
await page.run("(store-remove *cards* (first (store-items *cards*)))");
page = await opened(second, browser);
check("what the user removed of the program's stays removed", await page.ask(NAMES), '("Ada" "John")');
page = await opened(first, browser);
check("the version before reads it too", await page.ask(NAMES), '("Ada" "John")');

// A version without the class, and the one after it, which has it again.
browser = new Browser();
page = await opened(first, browser);
await page.run(`(defclass note () ((on :initarg :on :accessor on) (text :initform "hm")) (:metaclass stored-class))`);
await page.run("(defvar *notes* (make-store :journalled t))");
await page.run("(setq quokka::%store-keys (quokka::%keys-of-stores))");
await page.run(`(store-add *cards* (make-instance 'card :name "Ada"))`);
await page.run("(store-add *notes* (make-instance 'note :on (first (store-items *cards*))))");
await page.run("(with-transaction (*cards*) (setf (friend (first (store-items *cards*))) (first (store-items *notes*))))");
await page.run(`(store-add *cards* (make-instance 'card :name "alone"))`);
const before = print([...browser.rows.values()]);
page = await opened(first, browser);
check("only what can be read whole is there", await page.ask(NAMES), '("alone")');
check("the page is told", await page.said(), "((:KEPT :UNREAD 2))");
check("and nothing was written", print([...browser.rows.values()]), before);
await page.run(`(store-add *cards* (make-instance 'card :name "new"))`);
const third = await program(`${CARD}\n${CARDS}
(defclass note () ((on :initarg :on :accessor on)) (:metaclass stored-class))
(defvar *notes* (make-store :journalled t))`);
page = await opened(third, browser);
check("a version that can read it has all of it", await page.ask(`(list ${NAMES}
  (eq (first (store-items *cards*)) (on (friend (first (store-items *cards*))))))`), '(("Ada" "alone" "new") T)');

// ---- what is not kept ------------------------------------------------------------

browser = new Browser();
page = await opened(first, browser);
await page.run("(store-add (make-store :journalled t) (make-instance 'card))");
await page.run("(store-add (make-store :journalled t) (make-instance 'card))");
check("a store made as it ran, said once", await page.said(), "((:KEPT :NOT-ALL 0))");
page = await opened(first, browser);
await page.run(`(store-add *cards* (make-instance 'card :name "Ada"))`);
await page.run(`(store-add *cards* (make-instance 'card :name "John" :friend (first (store-items *cards*))))`);
await page.run("(store-remove *cards* (first (store-items *cards*)))");
await page.run(`(with-transaction (*cards*) (setf (name (first (store-items *cards*))) "Jon"))`);
check("a reference to what was removed is nothing to speak of", await page.said(), "NIL");
page = await opened(first, browser);
check("does not take the rest with it", await page.ask("(let ((c (first (store-items *cards*)))) (list (name c) (friend c)))"), '("Jon" NIL)');

// An object nobody touched refers to one that was removed: alone, in a list,
// in a vector. It stays, and the number is not given to another.
browser = new Browser();
page = await opened(first, browser);
for (const name of ["Ada", "Bea", "Cy"]) await page.run(`(store-add *cards* (make-instance 'card :name "${name}"))`);
await page.run(`(destructuring-bind (a b c) (store-items *cards*)
  (store-add *cards* (make-instance 'card :name "alone" :friend c))
  (store-add *cards* (make-instance 'card :name (list a c (list b c)) :friend (vector c b))))`);
await page.run("(store-remove *cards* (third (store-items *cards*)))");
page = await opened(first, browser);
check("the others stay", await page.ask("(length (store-items *cards*))"), "4");
check("with nothing to say", await page.said(), "NIL");
check("what was removed is nil, and gone from a list of cards", await page.ask(`(destructuring-bind (a b alone all) (store-items *cards*)
  (list (friend alone) (equal (name all) (list a nil (list b))) (svref (friend all) 0) (eq (svref (friend all) 1) b)))`),
  "(NIL T NIL T)");
await page.run(`(store-add *cards* (make-instance 'card :name "Dee"))`);
page = await opened(first, browser);
check("its number is no one else's", await page.ask("(friend (third (store-items *cards*)))"), "NIL");

// Taken out and put back, which is how one moves a card to the end: it is
// there once, and one that refers to it still does; so with the undo of it.
browser = new Browser();
page = await opened(first, browser);
await page.run(`(store-add *cards* (make-instance 'card :name "Ada"))`);
await page.run(`(store-add *cards* (make-instance 'card :name "John" :friend (first (store-items *cards*))))`);
const move = "(with-transaction (*cards*) (let ((c (first (store-items *cards*)))) (store-remove *cards* c) (store-add *cards* c)))";
const friends = "(mapcar (lambda (c) (list (name c) (and (friend c) (name (friend c))))) (store-items *cards*))";
await page.run(move);
check("a card moved to the end", await (await opened(first, browser)).ask(friends), '(("John" "Ada") ("Ada" NIL))');
await page.run("(store-undo *cards*)");
check("and back by an undo", await (await opened(first, browser)).ask(friends), '(("Ada" NIL) ("John" "Ada"))');
for (let i = 0; i < 4; i++) await page.run(move);
check("moved four times", await (await opened(first, browser)).ask(friends), '(("Ada" NIL) ("John" "Ada"))');
await page.run("(defvar *ada* (first (store-items *cards*)))");
await page.run("(store-remove *cards* *ada*)");
await page.run("(store-add *saved* *ada*)");
page = await opened(first, browser);
check("moved to another store", await page.ask(`(list ${friends} (eq (friend (first (store-items *cards*))) (second (store-items *saved*))))`),
      '((("John" "Ada")) T)');
await page.run("(store-remove *saved* (second (store-items *saved*)))");
check("and removed from that", await (await opened(first, browser)).ask(friends), '(("John" NIL))');

// Written while what it refers to was removed, which was then undone.
browser = new Browser();
page = await opened(first, browser);
await page.run(`(store-add *cards* (make-instance 'card :name "Ada"))`);
await page.run(`(store-add *saved* (make-instance 'card :name "John" :friend (first (store-items *cards*))))`);
await page.run("(store-remove *cards* (first (store-items *cards*)))");
await page.run(`(with-transaction (*saved*) (setf (name (second (store-items *saved*))) "Jon"))`);
check("a friend removed", await (await opened(first, browser)).ask("(friend (second (store-items *saved*)))"), "NIL");
await page.run("(store-undo *cards*)");
check("and back again", await (await opened(first, browser)).ask("(name (friend (second (store-items *saved*))))"), '"Ada"');

// Only a list of nothing but cards gets shorter.
browser = new Browser();
page = await opened(first, browser);
for (const name of ["Ada", "Bea"]) await page.run(`(store-add *cards* (make-instance 'card :name "${name}"))`);
await page.run(`(destructuring-bind (a b) (store-items *cards*)
  (store-add *cards* (make-instance 'card :name (list :owner a :count 3) :friend (list (cons a 5) (list a 7) (cons 1 a) (list a b) (list a))))
  (store-remove *cards* a))`);
page = await opened(first, browser);
check("a pair and a property list keep their shape", await page.ask(`(let ((c (second (store-items *cards*))))
  (list (name c) (subst :bea (first (store-items *cards*)) (friend c))))`),
  "((:OWNER NIL :COUNT 3) ((NIL . 5) (NIL 7) (1) (:BEA) NIL))");

// An older version edits what a newer one wrote.
const phones = await program(`(defclass card () ((name :initarg :name :initform nil :accessor name)
    (phone :initarg :phone :initform "none" :accessor phone)) (:metaclass stored-class))\n${CARDS}`);
browser = new Browser();
page = await opened(phones, browser);
await page.run(`(store-add *cards* (make-instance 'card :name "Ada" :phone "123"))`);
page = await opened(first, browser);
await page.run(`(with-transaction (*cards*) (setf (name (first (store-items *cards*))) "Ada L."))`);
page = await opened(phones, browser);
check("a slot the older version does not know is not lost", await page.ask(
  "(let ((c (first (store-items *cards*)))) (list (name c) (phone c)))"), '("Ada L." "123")');

// A newer version whose initform fails for some.
browser = new Browser();
page = await opened(first, browser);
await page.run(`(store-add *cards* (make-instance 'card :name "John"))`);
await page.run(`(store-add *cards* (make-instance 'card :name "bad"))`);
await page.run(`(store-add *cards* (make-instance 'card :name "alone"))`);
await page.run(`(with-transaction (*cards*) (setf (friend (first (store-items *cards*))) (second (store-items *cards*))))`);
await page.run("(with-transaction (*saved*) (setf (volume *settings*) (second (store-items *cards*))))");
const picky = await program(`${CARD}\n${CARDS}\n${SETTINGS(5)}
(defmethod shared-initialize :after ((c card) slots &key)
  (when (and (slot-boundp c 'name) (equal (name c) "bad")) (error "no")))
(defclass card () ((name :initarg :name :initform nil :accessor name)
                   (friend :initarg :friend :initform nil :accessor friend) (more :initform 1))
  (:metaclass stored-class))`);
page = await opened(picky, browser);
check("what cannot be filled goes with what refers to it", await page.ask(`(list ${NAMES} (volume *settings*))`),
      '(("alone") 5)');
check("and is counted", await page.said(), "((:KEPT :UNREAD 3))");
page = await opened(first, browser);
check("and is there for a version that can", await page.ask(`(list ${NAMES} (name (volume *settings*)))`),
      '(("John" "bad" "alone") "bad")');
page = await opened(picky, browser);
await page.said();
await page.run("(with-transaction (*saved*) (setf (volume *settings*) 1))");
check("a change to an object whose row could not be read", await page.said(), "((:KEPT :NOT-ALL 0))");
page = await opened(first, browser);
check("is not written over it", await page.ask("(name (volume *settings*))"), '"bad"');

// The command loop ended while the rows were taken up.
page = await opened(first, browser);
await page.run("(setq quokka::%kept-taken-up :begun)");
await page.run("(quokka::%take-up-kept-data)");
const stood = print([...browser.rows.values()]);
await page.run(`(with-transaction (*cards*) (setf (name (first (store-items *cards*))) "blank"))`);
check("reading that was cut short", await page.said(), "((:KEPT :INTERRUPTED 0))");
check("writes nothing after it", print([...browser.rows.values()]), stood);

page = await opened(first, null);
check("a browser that keeps nothing", await page.said(), "((:KEPT :NOTHING 0))");
check("and the program runs", await page.ask(`(progn (store-add *cards* (make-instance 'card :name "x")) ${NAMES})`), '("x")');
page = await opened(await program(""), null);
check("a program with nothing to keep says nothing", await page.said(), "NIL");

// Rows no world wrote.
browser = new Browser();
for (const [i, text] of ['(', '"x"', "(DECK::CARD . 3)", "(DECK::CARD (DECK::NAME 1 2))", "(NOWHERE::CARD)",
                         "(COMMON-LISP:CONS)", "#.(car 1)", '(DECK::CARD (DECK::NAME (:STORED "DECK::*CARDS*" 9000000)))',
                         '(DECK::CARD (DECK::NAME (:STORED . 1)))'].entries()) {
  browser.rows.set(String(i), ["DECK::*CARDS*", 2_000_000 + i, text]);
}
browser.rows.set("fine", ["DECK::*CARDS*", 3_000_000, '(DECK::CARD (DECK::NAME "Ada"))']);
browser.rows.set("other", ["DECK::*OTHER*", 1, "NIL"]);
page = await opened(first, browser);
check("rows no world wrote", `${await page.ask(NAMES)} ${await page.said()}`, '("Ada") ((:KEPT :UNREAD 10))');

// ---- the id, and an object's number ------------------------------------------------

check("an id of its own", (await program("", { clauses: '(:application-id "org.example.deck")' })).id, "org.example.deck");
const open = await program(`${CARD}\n${CARDS}\n${SETTINGS(5)}`, { kind: "open", clauses: '(:application-id "org.example.deck")' });
browser = new Browser();
page = await opened(open, browser);
await page.run(`(store-add *cards* (make-instance 'card :name "Ada"))`);
check("an open page's rows are a locked one's", await (await opened(first, browser)).ask(NAMES), '("Ada")');
check("the id is exported", await page.ask(
  `(and (search "(:application-id \\"org.example.deck\\")" 
     (string-downcase (format nil "~A" (quokka::%export-files "deck")))) t)`), "T");
check("also when the loader writes the system", await page.ask(
  "(second (assoc :application-id (cddr (quokka::%system-definition-form (find-system :deck)))))"), '"org.example.deck"');
await page.run(`(defmethod make-load-form ((c card) &optional e) (declare (ignore e)) (list 'make-instance ''card :name (name c)))
(defvar *levels* (make-store :contents (list (make-instance 'card :name "1") (make-instance 'card :name "2") (make-instance 'card :name "3"))))`);
const numbers = "(make-load-form *levels*)";
check("numbers in order are left out", /NUMBERS/.test(await page.ask(numbers)), false);
await page.run("(store-remove *levels* (second (store-items *levels*)))");
check("a gap in them is written", await page.ask(numbers), /:NUMBERS \(QUOTE \(1 3\)\)|:NUMBERS '\(1 3\)/);
await page.run(`(quokka::%remember-object *levels* (make-instance 'card :name "4") 1000001)`);
check("an object of the user's follows them", await page.ask(numbers), /1 3 4\)/);
check("and made again", await page.ask(`(make-load-form (make-store :numbers '(1 3)
  :contents (list (make-instance 'card) (make-instance 'card))))`), /1 3\)/);

// ---- the page's half ------------------------------------------------------------------

check("entries", print(entriesOf(entriesText(["", "a🦘:1", "b"]))), '("" "a🦘:1" "b")');
const troubles = [];
let mood = "full";
const wrote = [];
const kept = new Kept({ rows: [], async write(changes) {
  if (mood === "full") throw Object.assign(new Error("no"), { name: "QuotaExceededError" });
  wrote.push(changes.map((row) => print(row)).sort().join(" "));
  return mood === "fine";
} }, (trouble) => troubles.push(trouble));
const error = console.error;
console.error = () => {};
kept.add(entriesText(['(("a" 1 "x") ("a" 2 "y"))']));
await kept.written();
console.error = error;
check("a full disk is said", String(troubles), /storage is full/);
mood = "fine";
kept.add(entriesText(['(("a" 1 "NIL"))', '(("a" 3 "z"))']));
await kept.written();
check("what waited is written with the next, the last row of each", String(wrote),
      '("a" 1 "NIL") ("a" 2 "y") ("a" 3 "z")');
check("and said to be well again", String(troubles.at(-1)), "null");
mood = "replaced";
kept.add(entriesText(['(("a" 4 "w"))']));
await kept.written();
kept.add(entriesText(['(("a" 5 "w"))']));
await kept.written();
check("a page that was replaced says so and stops", `${wrote.length} ${troubles.at(-1)}`, /^2 This application was opened/);

if (failed) process.exit(1);
console.log("an application's data was kept, from one version to the next");
