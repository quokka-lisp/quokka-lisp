// The tutorials as tests (#332, #274).
//
// A tutorial in `docs/tutorials/` is followed from its own text, as Python's
// `doctest` runs the examples in a docstring: each code block is a program to
// type, a command, or a conversation at the prompt with the answers it should
// give. There is no second copy of the program to fall behind the first.
//
// `readTutorial` takes a tutorial apart; `Person` is someone at the
// environment, who types, clicks and reads the screen through the renderer's
// model, with no browser. `smoke-wasm.mjs` follows the tutorials with them;
// `export-page-test.mjs` takes the programs only.
import { readFileSync } from "node:fs";
import { Model, reportEdit } from "../crates/quokka-wasm/www/renderer.js";
import { print, kw } from "../crates/quokka-wasm/www/sexp.js";

// A tutorial's sections by number, each with its blocks in order. A block is
//   { kind: "program", forms }          ```lisp: forms, a blank line apart
//   { kind: "conversation", exchanges } `HANOI> (solve 3)` and what it answers
//   { kind: "command", text }           a line for the command line
//   { kind: "output", text }            what the last program printed
export function readTutorial(name) {
  const text = readFileSync(new URL(`../docs/tutorials/${name}.md`, import.meta.url), "utf8");
  const sections = new Map();
  let number = 0;
  let block = null;
  for (const line of text.split("\n")) {
    if (block) {
      if (line !== "```") { block.lines.push(line); continue; }
      if (!sections.has(number)) sections.set(number, []);
      sections.get(number).push(blockOf(block));
      block = null;
    } else if (line.startsWith("```")) {
      block = { language: line.slice(3), lines: [] };
    } else if (/^\s+```/.test(line)) {
      // It would be read as prose, and nobody would follow it.
      throw new Error(`${name}: a code block is indented: ${line}`);
    } else {
      const heading = /^## (\d+)\. /.exec(line);
      if (heading) number = Number(heading[1]);
    }
  }
  if (block) throw new Error(`${name}: a code block is not closed`);
  return sections;
}

function blockOf({ language, lines }) {
  const text = lines.join("\n");
  if (language === "lisp") return { kind: "program", forms: formsOf(text) };
  if (PROMPT.test(text)) return { kind: "conversation", exchanges: exchangesOf(lines) };
  if (/^[A-Z][a-z]/.test(text) && lines.length === 1) return { kind: "command", text };
  return { kind: "output", text };
}

export const formsOf = (text) =>
  text.split(/\n\s*\n/).map((form) => form.trim()).filter((form) => form !== "");

// Every form of the program in SECTIONS, a list of section numbers.
export const programOf = (tutorial, sections) =>
  sections.flatMap((number) => tutorial.get(number) ?? [])
    .filter((block) => block.kind === "program").flatMap((block) => block.forms);

// A prompt: a package's name, or a debugger's level.
const PROMPT = /^([A-Z][A-Z0-9.-]*>|\d+\]) /;

// `HANOI> (solve 3)` and the lines under it, up to the next prompt. A form
// goes on over the lines after its first until its parentheses close; the
// tutorials have none in a string or a character there.
function exchangesOf(lines) {
  const exchanges = [];
  let open = 0;
  for (const line of lines) {
    const prompt = PROMPT.exec(line);
    const last = exchanges.at(-1);
    if (prompt) {
      exchanges.push({ prompt: prompt[0], input: line.slice(prompt[0].length), answer: [] });
      open = depth(line.slice(prompt[0].length));
    } else if (open > 0) {
      last.input += `\n${line}`;
      open += depth(line);
    } else last.answer.push(line);
  }
  return exchanges.map((e) => ({ ...e, answer: e.answer.join("\n").trimEnd() }));
}
const depth = (line) => (line.match(/\(/g) ?? []).length - (line.match(/\)/g) ?? []).length;

const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

// Someone who follows TUTORIAL in the world of VM.
export class Person {
  // Someone at VM's environment, following TUTORIAL, called NAME.
  constructor(vm, name, tutorial = new Map()) {
    this.vm = vm;
    this.name = name;
    this.tutorial = tutorial;
    // Each block followed, with the places in it of the forms that were.
    this.followed = new Map();
    // What the world asked of the page: `[what, ...arguments]`.
    this.asked = [];
    this.screen = new Model((kind, ...rest) => {
      // Every report of an edit is a change to the last (#309): a world that
      // asks for the whole text has lost its place, and nothing here loses one.
      if (kind === "set" && rest[1] === "report") this.fail("the world asked for an editor's whole text");
      if (kind === "host" || kind === "download") this.asked.push(kind === "host" ? [rest[0], ...rest[1]] : [kind, ...rest]);
    });
    vm.start("%RUN-ENVIRONMENT");
    this.settle();
  }

  fail(what, shown = this.screen.dump()) {
    console.error(`the tutorial ${this.name}: ${what}\n${shown}`);
    process.exit(1);
  }

  section(number) { return this.tutorial.get(number) ?? this.fail(`there is no code in section ${number}`); }

  mark(block, index) {
    if (!this.followed.has(block)) this.followed.set(block, new Set());
    this.followed.get(block).add(index);
  }

  // A form of a program that the tutorial has you put somewhere else than
  // at the listener's prompt.
  take(block, index = 0) {
    const form = block.forms?.[index] ?? this.fail(`there is no form ${index} in ${JSON.stringify(block)}`);
    this.mark(block, index);
    return form;
  }

  // The end of the tutorial: every block, and every form in one, was
  // followed. So one added to the text and not to the test is noticed.
  finished() {
    for (const [number, blocks] of this.tutorial) {
      for (const block of blocks) {
        const left = block.kind === "program" ? block.forms.find((_, i) => !this.followed.get(block)?.has(i))
          : this.followed.has(block) ? undefined : JSON.stringify(block);
        if (left !== undefined) this.fail(`nobody followed this, in section ${number}:\n${left}`, "");
      }
    }
  }

  settle() {
    let slices = 0;
    while (this.vm.run(20000)) if (++slices > 100000) this.fail("the environment did not settle");
    this.screen.applyText(this.vm.take_messages());
  }

  send(name, ...plist) {
    this.vm.post_event(print([kw(name), ...plist.map((x, i) => (i % 2 ? x : kw(x)))]));
    this.settle();
  }

  // ---- what is on the screen

  // Every node on the desktop shown that TEST is true of.
  all(test, within = this.screen.root) {
    const found = [];
    const walk = (node) => {
      if (!node) return;
      if (node.kind === "split") { node.parts.forEach((part) => walk(part.node)); return; }
      if (test(node)) found.push(node);
      node.children.forEach(walk);
    };
    walk(within);
    return found;
  }

  tile(title) {
    return this.all((n) => n.kind === "tile" && this.screen.dump(n).startsWith(`== ${title}`))[0];
  }

  // The same, which has to be there: what looks for a button in a tile that
  // is gone would otherwise find one in another.
  at(title) { return this.tile(title) ?? this.fail(`there is no tile titled ${title}`); }

  text(title) {
    const tile = this.tile(title);
    return tile ? this.screen.dump(tile) : null;
  }

  editors(title) {
    return this.all((n) => n.kind === "editor", this.at(title));
  }

  button(title, label) {
    const tile = title ? this.at(title) : this.screen.root;
    const button = this.all((n) => n.kind === "button" && n.props.label === label, tile)[0];
    if (!button) this.fail(`there is no button ${label} in ${title ?? "the environment"}`);
    return button;
  }

  // The presentation in the tile TITLE that shows TEXT, the last of several.
  shown(title, text) {
    const found = this.all((n) => n.kind === "presentation" && this.screen.dump(n).trim() === text,
                           this.at(title)).at(-1);
    if (!found) this.fail(`nothing in ${title} shows ${text}`);
    return found;
  }

  // The tile TITLE reads WANTED, all of it.
  expect(title, wanted, what) {
    const got = this.text(title);
    if (got !== wanted) this.fail(`${what}: the tile ${title} should read\n${wanted}\nand reads`, got ?? undefined);
  }

  // The screen, or the tile TITLE, has TEXT somewhere.
  expectText(text, what, title = null) {
    const got = title ? this.text(title) : this.screen.dump();
    if (!got?.includes(text)) this.fail(`${what}: ${JSON.stringify(text)} is not there`, got ?? undefined);
  }

  // ---- what a person does

  key(node, key, modifiers = [], at = 0) {
    this.send("key", "target", node.id, "key", key, "code", key, "modifiers", modifiers.map(kw),
              "start", at, "end", at);
  }

  // TEXT in place of what EDITOR holds, and then KEY.
  type(editor, text, key = null, modifiers = []) {
    editor.props.text = text;
    this.vm.post_event(reportEdit(editor, text, text.length, text.length, this.screen.protocol));
    this.settle();
    if (key) this.key(editor, key, modifiers, text.length);
  }

  // A click on a button, and a press on anything else, which selects it.
  click(node) { this.send("click", "target", node.id); }
  select(node) { this.point(node, 0); }
  point(node, button) {
    this.send("pointer", "target", node.id, "action", kw("down"), "x", 1, "y", 1, "button", button);
  }

  press(title, label) { this.click(this.button(title, label)); }

  // Choose LABEL from the menu a right press on NODE opens.
  choose(node, label) {
    this.point(node, 2);
    const menu = this.all((n) => n.kind === "menu")[0];
    if (!menu) this.fail("a right press should open a menu");
    const item = this.all((n) => n.kind === "button" && n.props.label === label, menu)[0];
    if (!item) this.fail(`the menu has no ${label}`, this.screen.dump(menu));
    this.click(item);
  }

  command(text) {
    const line = this.all((n) => n.kind === "editor" && same(n.props.keys, ["Enter", "Escape"])).at(-1);
    this.type(line, text, "Enter");
  }

  // TEXT at the listener's prompt, or the debugger's, and what it answered:
  // everything up to the next prompt.
  enter(text) {
    const input = this.editors("Listener").at(-1);
    this.type(input, text, "Enter");
    const shown = this.text("Listener");
    const entered = `[${text}]\n`;
    const at = shown.lastIndexOf(entered);
    if (at < 0) this.fail(`the listener does not show ${text}`, shown);
    const rest = shown.slice(at + entered.length);
    const next = rest.search(/^([A-Z][A-Z0-9.-]*>|\d+\]) \[/m);
    return (next < 0 ? rest : rest.slice(0, next)).trimEnd();
  }

  // TEXT in the definition editor titled TITLE, installed with Cmd-Enter.
  install(title, text) {
    const [editor] = this.editors(title);
    this.type(editor, text, "Enter", ["meta"]);
  }

  // ---- following the tutorial's blocks

  follow(block, last = "") {
    if (block.kind !== "program") this.mark(block, 0);
    switch (block.kind) {
      case "program": return block.forms.map((_, i) => {
        const form = this.take(block, i);
        const answer = this.enter(form);
        if (answer.includes("debugger invoked")) this.fail(`this should go in without an error:\n${form}`, answer);
        return answer;
      }).join("\n");
      case "conversation": for (const exchange of block.exchanges) this.converse(exchange); return "";
      case "command": this.command(block.text); return "";
      case "output":
        if (!last.includes(block.text)) this.fail(`the listener should have shown\n${block.text}`, last);
        return "";
    }
  }

  // Every block of BLOCKS in order.
  followAll(blocks) { blocks.reduce((last, block) => this.follow(block, last), ""); }

  // An answer is what the tutorial prints, to the character. The debugger's
  // names the thread and the frame, which the tutorial says will differ, so
  // of it each line has to be there, in order.
  converse({ prompt, input, answer }) {
    const waiting = this.text("Listener").split("\n").at(-2) ?? "";
    if (!`${waiting}\n`.includes(prompt)) this.fail(`the prompt should be ${prompt}`, waiting);
    const got = this.enter(input);
    if (!answer.includes("debugger invoked")) {
      if (got !== answer) this.fail(`${input} should have answered\n${answer}\nand answered`, got);
      return;
    }
    const plain = (line) => line.replace(/listener form \d+/, "listener form");
    const lines = got.split("\n").map(plain);
    let from = 0;
    for (const line of answer.split("\n").map(plain).filter((l) => l !== "")) {
      const at = lines.indexOf(line, from);
      if (at < 0) this.fail(`the debugger should have said\n${line}`, got);
      from = at + 1;
    }
  }
}
