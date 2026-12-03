// Code in the book is real code (#289).
//
// Every fenced block in book/src whose first line of code defines
// something — `(defun NAME`, `(defmacro NAME`, `(defmethod NAME`,
// `(defgeneric NAME`, or a Rust `fn NAME`, `pub fn NAME` and the like —
// that the system's own source also defines is looked for in the tree:
// it must stand in one source file. Lines are compared with the
// indentation and trailing space taken off, so a block may be shown at
// another indentation. A line holding `...` marks a cut; between cuts the
// block's lines must follow one another in the file exactly, leaving out
// only blank lines and comments. So a block may shorten the code where it
// says so, but may not change it or drop a line silently.
//
// A block that shows code as it was first written, on purpose, says so to
// the reader in a caption and to this check with the line
// `<!-- historical -->` directly above its fence; a block that shows a
// simpler version of a real definition to explain it (a `cadr` written out,
// say), with `<!-- example -->`. Nothing else exempts a block.
//
// What it does not see: a block that does not open with a definition (a
// fragment, a transcript, a call); a definition of a name the tree does not
// define, which is the reader's own example (`my-when`, `adder`) or a
// function since deleted; and a definition whose text is the same but which
// lives in another place than the chapter says.

import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";

const root = new URL("..", import.meta.url).pathname;

function walk(dir, keep, out = []) {
  for (const name of readdirSync(dir)) {
    if (name === "target" || name === "node_modules" || name === "pkg" || name.startsWith(".")) continue;
    const path = join(dir, name);
    if (statSync(path).isDirectory()) walk(path, keep, out);
    else if (keep(name)) out.push(path);
  }
  return out;
}

// The source a block may quote: the Lisp, the Rust, the page, the scripts.
const comment = /^(;|\/\/|#\[|\/\*|\*)/;

const sources = [
  ...walk(join(root, "lisp"), (n) => n.endsWith(".lisp")),
  ...walk(join(root, "crates"), (n) => /\.(rs|js|mjs|html)$/.test(n)),
  ...walk(join(root, "scripts"), (n) => /\.(sh|mjs|lisp)$/.test(n)),
  ...walk(join(root, "tests"), (n) => n.endsWith(".lisp")),
].map((path) => {
  const lines = readFileSync(path, "utf8").split("\n").map((l) => l.trim());
  return { path, lines, code: lines.filter((l) => l !== "" && !comment.test(l)) };
});

const definition = /^(\((defun|defmacro|defmethod|defgeneric)\s+\S|(pub(\([a-z]+\))?\s+)?(const\s+)?(unsafe\s+)?fn\s+\w)/;

// The name a definition's first line defines, and how the tree would
// define it: Lisp by the opening of the form, Rust by `fn NAME(` or
// `fn NAME<`.
function definedName(first) {
  const lisp = first.match(/^\((defun|defmacro|defmethod|defgeneric)\s+(\(setf\s+[^()\s]+\)|[^()\s]+)/);
  // A method is one method: its qualifiers and specializers are part of
  // its name, so the first line must match whole.
  if (lisp && lisp[1] === "defmethod") return (line) => line === first;
  if (lisp) {
    const name = lisp[2];
    return (line) => ["defun", "defmacro", "defmethod", "defgeneric"].some(
      (op) => line.startsWith(`(${op} ${name} `) || line === `(${op} ${name}`);
  }
  const rust = first.match(/fn\s+(\w+)/);
  const name = rust[1];
  return (line) => line.includes(`fn ${name}(`) || line.includes(`fn ${name}<`);
}
// Only the system's own source decides whether a block quotes it: the
// test files, and the Lisp inside the Rust tests' strings, define
// `my-when`, `adder` and `sq` too, as the book's examples do.
const isTest = (path) => path.startsWith(join(root, "tests"))
  || /\/crates\/[^/]+\/(tests|src\/unit)\//.test(path);
const defines = (test) => sources.some((s) => !isTest(s.path) && s.lines.some(test));

// Whether WANTED (trimmed lines, cuts removed) appears in order in LINES.
// A block is cut into runs at its `...` lines, a line that is only `...` or
// one that elides part of itself (`(cond ...)`). Each run must stand in the
// file exactly as it is, line after line, and the runs in the block's order;
// blank lines and comment lines are left out on both sides, so a block may
// drop a comment but never a line of code without a cut to show it.
function runs(body) {
  const out = [[]];
  for (const raw of body) {
    const line = raw.trim();
    if (line.includes("...")) {
      if (out[out.length - 1].length > 0) out.push([]);
    } else if (line !== "" && !comment.test(line)) {
      out[out.length - 1].push(line);
    }
  }
  return out.filter((run) => run.length > 0);
}

function inOrder(wanted, code) {
  let at = 0;
  for (const run of wanted) {
    let found = -1;
    for (let k = at; k + run.length <= code.length && found < 0; k++) {
      if (run.every((line, j) => code[k + j] === line)) found = k;
    }
    if (found < 0) return false;
    at = found + run.length;
  }
  return true;
}

let checked = 0;
const failures = [];
for (const chapter of walk(join(root, "book", "src"), (n) => n.endsWith(".md"))) {
  const text = readFileSync(chapter, "utf8").split("\n");
  for (let i = 0; i < text.length; i++) {
    const fence = text[i].match(/^(\s*)(```+)(\w*)\s*$/);
    if (!fence) continue;
    const end = text.findIndex((l, j) => j > i && l.trim() === fence[2]);
    if (end < 0) break;
    const body = text.slice(i + 1, end);
    const marked = i > 0 && ["<!-- historical -->", "<!-- example -->"].includes(text[i - 1].trim());
    const start = i + 1;
    i = end;
    const first = body.map((l) => l.trim()).find((l) => l !== "" && !comment.test(l));
    if (!first || !definition.test(first) || marked) continue;
    if (!defines(definedName(first))) continue;
    const wanted = runs(body);
    checked += 1;
    if (!sources.some((s) => inOrder(wanted, s.code))) {
      failures.push(`${relative(root, chapter)}:${start}: ${first}`);
    }
  }
}

for (const f of failures) console.error(`not in the tree: ${f}`);
if (failures.length > 0) {
  console.error(`${failures.length} of ${checked} code blocks are not the repository's code.`);
  console.error("Update the block from the source; or mark a first version with <!-- historical -->,");
  console.error("or a simplified version with <!-- example -->, above its fence, and say so in its caption.");
  process.exit(1);
}
console.log(`book: ${checked} code blocks, each found in the tree`);
