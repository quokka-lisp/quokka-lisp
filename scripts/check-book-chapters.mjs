// A chapter the book names in its prose exists (#295).
//
// The book points at its own chapters by number in running text, "as
// chapter 27 showed", "chapters 80 and 82", and a link check does not see
// those. When chapters were inserted or renumbered, such numbers were left
// pointing at the wrong chapter or at none. This check reads every chapter
// number written after "chapter" or "chapters" outside code, and fails for
// one that no chapter file in SUMMARY.md has.
//
// What it cannot see: a number that exists but is the wrong chapter. That
// needs a reader; the check only catches the ones that point at nothing.
// A chapter of another book ("the Garbage Collection Handbook, chapter 9")
// is read as ours too, and passes or fails by the same rule; one that fails
// is written without the word, or as "§9".

import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";

const root = new URL("..", import.meta.url).pathname;
const src = join(root, "book", "src");

const summary = readFileSync(join(src, "SUMMARY.md"), "utf8");
const chapters = new Set([...summary.matchAll(/\/(\d+)-[^/)]+\.md\)/g)].map((m) => Number(m[1])));

function walk(dir, out = []) {
  for (const name of readdirSync(dir)) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) walk(path, out);
    else if (name.endsWith(".md") && name !== "SUMMARY.md") out.push(path);
  }
  return out;
}

// "chapter 9", "chapters 80 and 82", "chapters 50 to 71", "chapters 2, 7
// and 9": the word, then numbers joined by commas, "and", "or", "to" or a
// dash.
const reference = /\b[Cc]hapters?\s+(\d+(?:(?:\s*,\s*|\s+(?:and|or|to)\s+|\s*[-–]\s*)\d+)*)/g;

let seen = 0;
const failures = [];
for (const file of walk(src)) {
  let inFence = false;
  readFileSync(file, "utf8").split("\n").forEach((line, i) => {
    if (/^\s*```/.test(line)) inFence = !inFence;
    if (inFence) return;
    const prose = line.replace(/`[^`]*`/g, "");
    for (const m of prose.matchAll(reference)) {
      for (const n of m[1].match(/\d+/g).map(Number)) {
        seen += 1;
        if (!chapters.has(n)) failures.push(`${relative(root, file)}:${i + 1}: chapter ${n}`);
      }
    }
  });
}

for (const f of failures) console.error(`no such chapter: ${f}`);
if (failures.length > 0) {
  console.error(`${failures.length} of ${seen} chapter references name no chapter in SUMMARY.md.`);
  process.exit(1);
}
console.log(`book: ${seen} chapter references, each to a chapter that exists`);
