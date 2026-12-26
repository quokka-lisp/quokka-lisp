// The renderer (docs/display.md; phase 4 step F, #140).
//
// The world decides what is on the screen and sends messages saying so;
// this file draws what it is told and reports what the person does. It
// decides nothing: not what a key means, not where a viewer goes, not what
// colour an ink is (the theme's CSS does that). It is in two halves.
//
// The **model** applies messages to a tree of plain objects, one for each
// record the page has, found by the record's number. It knows no DOM, so
// it runs in Node, where scripts/smoke-wasm.mjs drives a real world through
// it and prints the screen as text: the "text-dump renderer" that
// docs/design.md's testing table asks for.
//
// The **view** keeps the DOM in step with the model. The model tells it
// about every change, and it changes the one element the change is about.

import { readForms, print, isSym, kw, Sym } from "./sexp.js";
import { prepare, marks, nameAround } from "./delimiters.js";
import { staysInside, zip } from "./zip.js";

// ---------------------------------------------------------------------------
// The model

// A node: { kind, id, props, children, text, parent }. A split, which is
// layout and not a record, has kind "split", a direction and parts of
// { weight, node }. Each viewer is in a tile, whose frame (title and
// command bar) the world draws like anything else (#206).
// The display protocol this page knows (`%display-protocol` in the world).
const PROTOCOL = 3;

// A name from the world as part of a class name: an ink's, a family's, a
// role's. Lower case, and anything but a letter, a digit, `-` or `_`
// becomes `_`, so a name can never add a class of its own, or a selector,
// and an ink's class and its rule in the theme always agree (#237).
export const className = (name) => String(name).toLowerCase().replace(/[^a-z0-9_-]/g, "_");

// A colour as the world sends one, `#rrggbb` (`%check-colour`). The page
// takes nothing else, since it puts colours into CSS (#237).
const COLOUR = /^#[0-9a-fA-F]{6}$/;
// The least a part of a split is dragged down to, in CSS pixels (#337).
const LEAST_PART = 80;

export class Model {
  constructor(observer = null) {
    this.nodes = new Map();
    this.root = null;
    this.focus = null;
    this.observer = observer;
    // The protocol the world speaks, which each `:reset` says.
    this.protocol = 1;
    // The world's theme (#150): each ink's colours, light and dark, and the
    // looks of its roles, such as the listener's `:note`.
    this.theme = { inks: new Map(), roles: new Map(), scheme: "auto" };
  }

  // Apply the text of what `take_messages` returned: any number of
  // `%display` batches, each a list of messages, each batch read and applied
  // before the next is read. Whether all of it could be read: when a batch
  // cannot be, the ones before it stand, and it and the rest are lost, since
  // where the next one starts is not known; the page then asks the world to
  // send everything again. All the batches were read first until #240, so
  // one cut off at the end lost a good `:reset` before it, and the screen
  // stayed out of step with the world's records.
  applyText(text) {
    try {
      for (const batch of readForms(text)) this.applyBatch(batch);
    } catch (error) {
      // A page that threw here stopped running the world for good (#191),
      // which is worse than a stale screen. A list nested deeper than the
      // stack is a RangeError, caught here too.
      console.error("cannot read what the world sent", error);
      return false;
    }
    return true;
  }

  applyBatch(batch) {
    if (!Array.isArray(batch)) return;
    for (const message of batch) {
      try {
        this.apply(message);
      } catch (error) {
        // A message the page cannot apply is the world's mistake, or a
        // newer world's message; it is reported and skipped, and the
        // rest still apply.
        console.error("cannot apply", print(message), error);
      }
    }
  }

  apply(message) {
    if (!Array.isArray(message) || !(message[0] instanceof Sym)) return;
    const [head, ...args] = message;
    switch (head.name) {
      case "reset": {
        // A world says which protocol it speaks; one newer than this page
        // knows may mean something else by a message the page thinks it
        // understands, and the page says so.
        const said = args.indexOf(args.find((a) => a instanceof Sym && a.name === "protocol"));
        const protocol = said >= 0 ? args[said + 1] : 1;
        if (typeof protocol === "number" && protocol > PROTOCOL) {
          console.warn(`the world speaks display protocol ${protocol}; this page knows ${PROTOCOL}`);
        }
        this.protocol = typeof protocol === "number" ? protocol : 1;
        this.nodes.clear();
        this.root = this.build(args[0], null);
        this.focus = null;
        this.notify("reset", this.root);
        break;
      }
      case "layout": {
        const before = this.viewers(this.root);
        this.root = this.relayout(args[0]);
        // A viewer the new layout leaves out is gone from the screen, and
        // from the table: kept, it and everything in it stayed for good.
        const kept = new Set(this.viewers(this.root));
        for (const viewer of before) if (!kept.has(viewer)) this.forget(viewer);
        this.notify("layout", this.root);
        break;
      }
      case "append":
      case "insert": {
        const parent = this.nodes.get(args[0]);
        if (!parent) return;
        const before = head.name === "insert" ? this.nodes.get(args[1]) : null;
        const node = this.build(head.name === "insert" ? args[2] : args[1], parent);
        const at = before ? parent.children.indexOf(before) : -1;
        if (at < 0) parent.children.push(node);
        else parent.children.splice(at, 0, node);
        this.notify("add", node, before && at >= 0 ? before : null);
        break;
      }
      case "replace": {
        const old = this.nodes.get(args[0]);
        if (!old || !old.parent) return;
        // The old subtree is forgotten before the new one is built: a
        // replacement may use the same identities, and forgetting last
        // took the new nodes out of the table with the old (#191).
        const parent = old.parent;
        const at = parent.children.indexOf(old);
        this.forget(old);
        const node = this.build(args[1], parent);
        parent.children[at] = node;
        this.notify("replace", node, old);
        break;
      }
      case "remove": {
        const node = this.nodes.get(args[0]);
        if (!node) return;
        if (node.parent) {
          const siblings = node.parent.children;
          siblings.splice(siblings.indexOf(node), 1);
        }
        this.forget(node);
        this.notify("remove", node);
        break;
      }
      case "append-text": {
        // More of a text record's text: what was written since the world
        // last told the page.
        const node = this.nodes.get(args[0]);
        if (!node || node.kind !== "text" || typeof args[1] !== "string") return;
        node.text += args[1];
        this.notify("append-text", node, args[1]);
        break;
      }
      case "set": {
        const node = this.nodes.get(args[0]);
        if (!node) return;
        for (let i = 1; i + 1 < args.length; i += 2) {
          const name = args[i] instanceof Sym ? args[i].name : String(args[i]);
          const value = args[i + 1];
          if (name === "edit" && node.kind === "editor") {
            node.lastEdit = applyEdit(node, value);
            this.notify("set", node, name);
            continue;
          }
          if (name === "text" && node.kind === "text") node.text = value ?? "";
          else if (value === null) delete node.props[name];
          else node.props[name] = value;
          this.notify("set", node, name);
        }
        break;
      }
      case "report": {
        // The world missed a report of an editor's text: the whole of it.
        const node = this.nodes.get(args[0]);
        if (!node || node.kind !== "editor") return;
        node.sent = undefined;
        this.notify("set", node, "report");
        break;
      }
      case "focus": {
        const node = this.nodes.get(args[0]);
        if (!node) return;
        this.focus = node;
        this.notify("focus", node);
        break;
      }
      case "theme": {
        // `(:theme (:name n :inks ((ink light dark)...) :roles ((role . plist)...)))`
        const theme = plist(args[0]);
        // Which of each ink's colours to use: `:light`, `:dark` or `:auto`,
        // what the person's system prefers (#242).
        const scheme = theme.scheme instanceof Sym ? theme.scheme.name : "auto";
        this.theme = { inks: new Map(), roles: new Map(), scheme };
        this.addInks(theme.inks);
        for (const role of Array.isArray(theme.roles) ? theme.roles : []) {
          if (Array.isArray(role) && role[0] instanceof Sym) {
            this.theme.roles.set(role[0].name, plist(role.slice(1)));
          }
        }
        this.notify("theme");
        break;
      }
      case "theme-inks":
        // More inks, or new colours for some: `define-ink`, `shade`.
        this.addInks(args[0]);
        this.notify("theme");
        break;
      case "upload":
        // Upload File (#306): ask the person for a file, which comes back
        // to the world as an `(:upload :name n :text t)` event.
        this.notify("upload");
        break;
      case "download":
        // Download File (#306): `(:download name text)`, saved on the
        // person's computer under NAME.
        if (typeof args[0] === "string" && typeof args[1] === "string") {
          this.notify("download", args[0], args[1]);
        }
        break;
      case "download-files": {
        // Export System (#329): `(:download-files archive (name text)...)`,
        // saved as one zip archive called ARCHIVE.
        const [archive, ...files] = args;
        if (typeof archive === "string" &&
            files.every((file) => Array.isArray(file) && file.length === 2 &&
                                  file.every((part) => typeof part === "string") &&
                                  staysInside(file[0]))) {
          this.notify("download", archive, zip(files));
        }
        break;
      }
      case "save-point":
      case "restore-save-point":
      case "forget-save-point":
      case "uncommitted":
      case "export-page":
      case "application-stopped":
      case "kept":
        // Save points, and how many definitions are not committed (#328):
        // the page that keeps the world keeps them. A system to make a web
        // page of, and an exported application that an error ended (#329)
        // or that has something to say about the data the page keeps (#344):
        // the page around the world sees to both. The model hands them
        // to its view, which hands them to the page's `host`; a page with
        // none, a test's, skips them.
        this.notify("host", head.name, args);
        break;
      default:
        // A message this page does not know: from a newer world. Skipped.
        break;
    }
  }

  // An ink whose colours are not `#rrggbb` is left out: the world checks
  // them, and the page does not trust that it did.
  addInks(inks) {
    for (const ink of Array.isArray(inks) ? inks : []) {
      if (!(Array.isArray(ink) && ink[0] instanceof Sym && COLOUR.test(ink[1]))) continue;
      const dark = ink[2] === undefined ? ink[1] : ink[2];
      if (COLOUR.test(dark)) this.theme.inks.set(ink[0].name, { light: ink[1], dark });
    }
  }

  // A node from its S-expression, `(kind id properties child...)`, or a
  // split `(:split direction (weight layout)...)`. A layout's leaves are
  // tiles.
  build(form, parent) {
    if (!Array.isArray(form) || !(form[0] instanceof Sym)) return null;
    const kind = form[0].name;
    if (kind === "split") {
      return {
        kind, parent,
        direction: form[1] instanceof Sym ? form[1].name : "horizontal",
        parts: form.slice(2).map(([weight, layout]) => ({
          weight: typeof weight === "number" ? weight : 1,
          node: this.build(layout, null),
        })),
      };
    }
    const node = { kind, id: form[1], props: plist(form[2]), children: [], text: "", parent };
    if (kind === "text") {
      node.text = typeof form[3] === "string" ? form[3] : "";
    } else {
      for (const child of form.slice(3)) {
        const built = this.build(child, node);
        if (built) node.children.push(built);
      }
    }
    this.nodes.set(node.id, node);
    return node;
  }

  // The tiles in a layout, which is a tile or a split of layouts.
  viewers(layout) {
    if (!layout) return [];
    if (layout.kind === "split") return layout.parts.flatMap((part) => this.viewers(part.node));
    return [layout];
  }

  // A layout whose tiles are known keeps their contents.
  relayout(form) {
    if (Array.isArray(form) && isSym(form[0], "tile") && this.nodes.has(form[1])) {
      const node = this.nodes.get(form[1]);
      Object.assign(node.props, plist(form[2]));
      // Sent whole all the same, it was off the page for a moment, and the
      // world has forgotten what its editors reported (#309).
      if (form.length > 3) this.forgetReports(node);
      return node;
    }
    if (Array.isArray(form) && isSym(form[0], "split")) {
      return {
        kind: "split",
        direction: form[1] instanceof Sym ? form[1].name : "horizontal",
        parts: form.slice(2).map(([weight, layout]) => ({
          weight: typeof weight === "number" ? weight : 1,
          node: this.relayout(layout),
        })),
      };
    }
    return this.build(form, null);
  }

  // The next report of every editor in NODE is of its whole text.
  forgetReports(node) {
    node.sent = undefined;
    for (const child of node.children) this.forgetReports(child);
  }

  // The shapes of a drawing, for the text dump: `ellipse rectangle`.
  shapes(node) {
    return node.children
      .map((c) => (c.kind === "group" || c.kind === "presentation"
        ? this.shapes(c)
        : c.props.type ? c.props.type.name : c.kind))
      .join(" ");
  }

  forget(node) {
    this.nodes.delete(node.id);
    if (this.focus === node) this.focus = null;
    for (const child of node.children) this.forget(child);
  }

  notify(...change) {
    if (this.observer) this.observer(...change);
  }

  // The screen as text, for tests: each tile's frame, its title between
  // equals signs and its buttons in braces (dashed when one does not
  // apply), then the viewer's contents, each block on lines of its own (a
  // row's on one), an editor's text in brackets, and what is struck out in
  // tildes. An open menu is a line of its own after `>>`.
  dump(node = this.root, inRow = false) {
    if (!node) return "";
    const struck = (text) => (node.props && node.props.strike ? `~${text}~` : text);
    const title = (n) => n.children.filter((c) => c.kind === "text" && c.props.title)
      .map((c) => c.text).join("");
    const buttons = (n) => n.children.filter((c) => c.kind === "button")
      .map((c) => this.dump(c)).join(" ");
    switch (node.kind) {
      case "split":
        return node.parts.map((p) => this.dump(p.node)).join("\n");
      case "frame": {
        const bar = buttons(node);
        if (!bar && !title(node)) return "";
        return `== ${title(node)} ==${bar ? ` ${bar}` : ""}\n`;
      }
      case "menu":
        return `>> ${title(node)}: ${buttons(node)}\n`;
      case "dialog":
        return `?? ${title(node)} ${buttons(node)}\n`;
      case "completions": {
        // `>> completions: mapc *mapcan mapcar | (mapcan function list &rest more)`,
        // the chosen one starred, then what is said under the list.
        const rows = node.children.filter((c) => c.kind === "presentation")
          .map((c) => `${c.props.selected ? "*" : ""}${c.children[0] ? c.children[0].text : ""}`);
        const notes = node.children.filter((c) => c.kind !== "presentation")
          .map((c) => this.dump(c).trim());
        return `>> completions: ${rows.join(" ")}${notes.length ? ` | ${notes.join(" | ")}` : ""}\n`;
      }
      case "button":
        return node.props.enabled ? `{${node.props.label ?? ""}}` : `{-${node.props.label ?? ""}-}`;
      case "tile":
      case "viewer":
        return node.children.map((c) => this.dump(c)).join("");
      case "text":
        return struck(node.text);
      case "editor":
        // A field not accepting what it holds is marked with a bang.
        return `[${node.props.text ?? ""}]${node.props.invalid ? "!" : ""}`;
      case "drawing":
        return `<drawing ${node.props.width}x${node.props.height}: ${this.shapes(node)}>\n`;
      // A table's row on a line, its cells between bars (#301).
      case "table":
        return node.children.map((c) => this.dump(c)).join("");
      case "row":
        return `| ${node.children.map((c) => this.dump(c).trim()).join(" | ")} |\n`;
      case "cell":
        return node.children.map((c) => this.dump(c, true)).join("");
      case "block": {
        const row = node.props.layout instanceof Sym && node.props.layout.name === "row";
        const inner = node.children.map((c) => this.dump(c, row)).join("");
        if (inRow || inner === "") return struck(inner);
        const line = inner.endsWith("\n") ? inner.slice(0, -1) : inner;
        return (line === "" ? "" : struck(line)) + "\n";
      }
      default:
        return node.children.map((c) => this.dump(c, inRow)).join("");
    }
  }
}

// A change the world made to a range of an editor's text, `(start end
// string expected)` in characters, applied to the text the page has now if
// the range still holds what the world saw there: the person may have typed
// on since the key that caused it, and a whole new text would wipe that out
// (`replace-editor-text`). Answers what happened, in units, for the view.
function applyEdit(node, value) {
  if (!Array.isArray(value)) return null;
  const [start, end, string, expected] = value;
  const text = node.props.text ?? "";
  const from = toUnits(text, start);
  const to = toUnits(text, end);
  if (typeof string !== "string" || text.slice(from, to) !== expected) return { applied: false };
  node.props.text = text.slice(0, from) + string + text.slice(to);
  return { applied: true, from, to, length: string.length };
}

// A property list as an object, keys in lower case.
function plist(list) {
  const out = {};
  if (!Array.isArray(list)) return out;
  for (let i = 0; i + 1 < list.length; i += 2) {
    const key = list[i] instanceof Sym ? list[i].name : String(list[i]);
    out[key] = list[i + 1];
  }
  return out;
}

// ---------------------------------------------------------------------------
// Events, as the world reads them

// A place in an editor's text is counted in characters on the wire, as the
// world counts a string, and in UTF-16 units by the browser: the two
// differ after any character outside the Basic Multilingual Plane, an
// emoji say, which is two units and one character. Sent uncounted, a
// newline the world inserted landed a place to the right for each such
// character before it (#193). The page converts, both ways, since it is
// the side that has the text in both forms.
//
// A pair is counted where it stands: an array of every character, made for
// each key, is a lot of garbage in a long text (#309).
const pairAt = (text, at) => (text.charCodeAt(at) & 0xfc00) === 0xd800
  && (text.charCodeAt(at + 1) & 0xfc00) === 0xdc00;
export const toCharacters = (text, units) => {
  if (typeof units !== "number") return units;
  const end = Math.max(0, Math.min(units, text.length));
  let count = end;
  for (let i = 0; i + 1 < end; i += 1) if (pairAt(text, i)) count -= 1;
  return count;
};
export const toUnits = (text, characters) => {
  if (typeof characters !== "number") return characters;
  let at = 0;
  for (let i = 0; i < characters && at < text.length; i += 1) at += pairAt(text, at) ? 2 : 1;
  return at;
};

// ---------------------------------------------------------------------------
// The margin beside an editor (#334)
//
// A package's text has a margin naming the definition each stretch of it
// is, `PRICE v2`. The world gives it as `:margin`, a list of `(start
// label)`, start in characters, an empty label for a stretch that defines
// nothing; a stretch runs to the next one's start. While you type, the page
// moves each start with the text and marks a stretch whose text is no longer
// what it was when the margin came, so that the world, which would have to
// read the whole text again to do it, is not asked on every key.

// The margin of TEXT, as the page keeps it: in units, in order, with each
// stretch's text as the world gave it.
export function marginOf(text, margin) {
  const entries = Array.isArray(margin)
    ? margin.filter((m) => Array.isArray(m) && typeof m[0] === "number") : [];
  const placed = entries
    .map(([start, label]) => ({ at: toUnits(text, start), label: typeof label === "string" ? label : "" }))
    .sort((a, b) => a.at - b.at);
  placed.forEach((m, i) => { m.original = stretchText(text, placed, i); });
  return placed;
}

const stretchText = (text, margin, i) =>
  text.slice(margin[i].at, i + 1 < margin.length ? margin[i + 1].at : text.length).trimEnd();

// A place in the text after the units FROM to TO were replaced by LENGTH
// units, as the caret moves (`update`): one inside what was replaced goes
// to the end of what replaced it. Text put in at a stretch's start goes
// before it, so a line typed above a stretch's first line is the stretch
// before's.
const shifted = (at, from, to, length) =>
  at >= to ? at + length - (to - from) : at > from ? from + length : at;

// MARGIN moved by an edit the world made, of the units FROM to TO.
export function shiftMarginBy(margin, from, to, length) {
  return margin.map((m) => ({ ...m, at: shifted(m.at, from, to, length) }));
}

// MARGIN moved from the text BEFORE to the text AFTER, typed by the
// person: the part the two share at their starts and at their ends is
// unchanged, and what lies between was replaced. The texts alone do not
// say where: deleting `(defun b ...)` before `(defun c ...)` shares
// `(defun ` at the start too. So the shared parts are bounded by what the
// page knows, the selection before the edit, START to END, and the caret
// after it, CARET: typing replaces the selection and leaves the caret
// after what it typed.
export function shiftMargin(margin, before, after, start = Infinity, end = 0, caret = Infinity) {
  if (before === after) return margin;
  const most = Math.min(before.length, after.length);
  const fromAtMost = Math.min(most, start, caret);
  let from = 0;
  while (from < fromAtMost && before[from] === after[from]) from += 1;
  const sameAtMost = Math.min(most - from, before.length - end, after.length - caret);
  let same = 0;
  while (same < sameAtMost && before[before.length - 1 - same] === after[after.length - 1 - same]) same += 1;
  return shiftMarginBy(margin, from, before.length - same, after.length - same - from);
}

// For each stretch, "changed" if its text is not what it was, "gone" if it
// has none left, and null if it is as it was.
export function marginStates(margin, text) {
  return margin.map((m, i) => {
    const now = stretchText(text, margin, i);
    return now === "" ? "gone" : now === m.original ? null : "changed";
  });
}

// An editor's text, whole; NUMBER counts the reports of one editor.
export const editEvent = (id, text, start, end, number = 0) =>
  print([kw("edit"), kw("target"), id, kw("text"), text,
         kw("start"), toCharacters(text, start), kw("end"), toCharacters(text, end),
         kw("number"), number]);

// What changed from BEFORE to AFTER, as [from, to, inserted]: AFTER is
// BEFORE with INSERTED in place of its units FROM to TO. The two halves of
// a pair are never parted, since the world has one character for them.
export function changedRange(before, after) {
  const most = Math.min(before.length, after.length);
  let from = 0;
  while (from < most && before.charCodeAt(from) === after.charCodeAt(from)) from += 1;
  if (from > 0 && (pairAt(before, from - 1) || pairAt(after, from - 1))) from -= 1;
  let same = 0;
  while (same < most - from
    && before.charCodeAt(before.length - 1 - same) === after.charCodeAt(after.length - 1 - same)) same += 1;
  if (same > 0 && (pairAt(before, before.length - same - 1) || pairAt(after, after.length - same - 1))) same -= 1;
  return [from, before.length - same, after.slice(from, after.length - same)];
}

// The report of editor NODE's text, TEXT, selected from START to END. The
// first is of the whole text and each after it of the change since the one
// before (#309), which NODE keeps as `sent`. Without it, the whole text is
// sent again: after a Stop, which throws away reports the world has not
// read, and when the world asks.
//
// PROTOCOL is what the world speaks: one older than 3, a world saved before
// it learnt this, is sent the whole text every time.
export function reportEdit(node, text, start, end, protocol) {
  const before = protocol >= 3 ? node.sent : undefined;
  const since = node.reports ?? 0;
  node.sent = text;
  node.reports = since + 1;
  if (before === undefined) return editEvent(node.id, text, start, end, node.reports);
  const [from, to, inserted] = changedRange(before, text);
  const first = toCharacters(before, from);
  const last = first + toCharacters(before.slice(from, to), to - from);
  return print([kw("edit"), kw("target"), node.id,
                kw("change"), [since, node.reports, first, last, inserted],
                kw("start"), toCharacters(text, start), kw("end"), toCharacters(text, end)]);
}

function modifiersOf(event) {
  const modifiers = [];
  if (event.shiftKey) modifiers.push(kw("shift"));
  if (event.ctrlKey) modifiers.push(kw("control"));
  if (event.altKey) modifiers.push(kw("alt"));
  if (event.metaKey) modifiers.push(kw("meta"));
  return modifiers;
}

// KIND is "key" for a key an editor's key table names, "key-down" or
// "key-up" for every key in a viewer that asks for them all (#148).
export function keyEvent(id, event, area = null, kind = "key") {
  const where = area
    ? [kw("start"), toCharacters(area.value, area.selectionStart),
       kw("end"), toCharacters(area.value, area.selectionEnd)]
    : [];
  return print([kw(kind), kw("target"), id, kw("key"), event.key, kw("code"), event.code,
                kw("modifiers"), modifiersOf(event), kw("repeat"), !!event.repeat, ...where]);
}

// A pointer pressed or let go over a record (#148): where, in the
// drawing's own units for a picture and in pixels from the record's corner
// for anything else, and which button.
export function pointerEvent(id, action, x, y, event) {
  const head = action === "move" ? [kw("pointer-move")] : [kw("pointer"), kw("action"), kw(action)];
  return print([...head, kw("target"), id, kw("x"), x,
                kw("y"), y, kw("button"), event.button, kw("modifiers"), modifiersOf(event)]);
}

// Does the viewer in tile NODE have a method for events of KIND (`key-down`,
// `key-up`, `pointer-move`)? Its tile says, as `:events` (#242).
export function wantsEvent(node, kind) {
  const events = node.props.events;
  return Array.isArray(events) && events.some((e) => e instanceof Sym && e.name === kind);
}

// A frame of the page's animation, and the seconds since the last (#148).
export function frameEvent(seconds) {
  return print([kw("frame"), kw("seconds"), seconds]);
}

// The name a key table uses for a key: "Enter", "Shift+Enter", "Meta+Enter".
// A key held with Alt is named by its place on the keyboard, "Alt+p" and
// "Alt+.", because Option on a Mac turns it into another character
// (Option-p is "π"), and the world's Meta-p is Alt-p (#200).
export function keyName(event) {
  let name = "";
  if (event.ctrlKey) name += "Control+";
  if (event.altKey) name += "Alt+";
  if (event.shiftKey) name += "Shift+";
  if (event.metaKey) name += "Meta+";
  let key = event.key;
  if (event.altKey && typeof event.code === "string") {
    const letter = /^Key([A-Z])$/.exec(event.code);
    if (letter) key = letter[1].toLowerCase();
    else if (event.code === "Period") key = ".";
  }
  return name + key;
}

// Does a key table want this key? An entry is a key's name, or a list of
// the name and conditions on the caret that the page checks itself, since
// it cannot ask the world first: `("ArrowUp" :caret :first-line)` is taken
// only with nothing selected and the caret on the editor's first line, so
// that elsewhere the arrow moves the caret as usual (#200).
export function wantsKey(keys, event, area = null) {
  if (!Array.isArray(keys)) return false;
  const name = keyName(event);
  return keys.some((entry) => {
    if (typeof entry === "string") return entry === name;
    if (!Array.isArray(entry) || entry[0] !== name) return false;
    const conditions = plist(entry.slice(1));
    if (conditions.caret instanceof Sym) {
      if (!area || area.selectionStart !== area.selectionEnd) return false;
      const where = conditions.caret.name;
      if (where === "first-line" && area.value.lastIndexOf("\n", area.selectionStart - 1) >= 0) return false;
      if (where === "last-line" && area.value.indexOf("\n", area.selectionEnd) >= 0) return false;
    }
    return true;
  });
}

// A Cmd-click (a Ctrl-click off a Mac) on a name in a Lisp editor, with
// where the click put the caret (#203).
export function pointEvent(id, area) {
  return print([kw("point"), kw("target"), id,
                kw("start"), toCharacters(area.value, area.selectionStart),
                kw("end"), toCharacters(area.value, area.selectionEnd)]);
}

const MAC = typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.platform || "");
// The modifier that turns a click on a name into opening it.
const linkKey = (event) => (MAC ? event.metaKey : event.ctrlKey);

// ---------------------------------------------------------------------------
// The view

export class View {
  // ROOT is the element the surface fills; POST sends an event's text to
  // the world.
  constructor(root, post) {
    this.root = root;
    this.post = post;
    this.model = new Model((...change) => this.change(...change));
    this.animating = false;
    // Where the pointer last went down, which is where a menu opens.
    this.lastPointer = { x: 0, y: 0 };
    root.addEventListener("pointerdown", (event) => this.pointer("down", event));
    // The caret moved in a Lisp editor: the pair at it is marked again.
    if (typeof document !== "undefined") {
      document.addEventListener("selectionchange", () => {
        const area = document.activeElement;
        if (area && area.marksLayer) this.drawMarks(area);
      });
    }
    root.addEventListener("pointerup", (event) => this.pointer("up", event));
    // The menu key, or Shift-F10, opens the menu of the presentation with
    // the focus, or of the tile (#241): a right press there, as the world
    // reads it. In an editor they are the browser's, which cuts and pastes.
    root.addEventListener("keydown", (event) => {
      if (!(event.key === "ContextMenu" || (event.shiftKey && event.key === "F10"))) return;
      const active = document.activeElement;
      if (!active || !root.contains(active) || active.closest("textarea")) return;
      const element = active.closest(".q-presentation") ?? active.closest(".q-tile");
      if (!element || !element.dataset.id) return;
      event.preventDefault();
      const box = element.getBoundingClientRect();
      this.lastPointer = { x: box.left, y: box.bottom };
      this.post(print([kw("pointer"), kw("action"), kw("down"), kw("target"), Number(element.dataset.id),
                       kw("x"), 0, kw("y"), 0, kw("button"), 2, kw("modifiers"), []]));
    });
    // The pointer's movement goes only to a tile whose viewer has a method
    // for `pointer-move` (#242), and at most once a frame: the last place
    // the pointer reached since the last one.
    this.moved = null;
    root.addEventListener("pointermove", (event) => {
      const tile = event.target.closest ? event.target.closest(".q-tile") : null;
      const node = tile ? this.model.nodes.get(Number(tile.dataset.id)) : null;
      if (!node || !wantsEvent(node, "pointer-move")) return;
      const waiting = this.moved !== null;
      this.moved = event;
      if (!waiting) {
        requestAnimationFrame(() => {
          const last = this.moved;
          this.moved = null;
          if (last) this.pointer("move", last);
        });
      }
    });
    // A right press is the world's (it opens the world's menu), except in
    // an editor, where the browser's menu cuts and pastes.
    root.addEventListener("contextmenu", (event) => {
      if (!(event.target.closest && event.target.closest("textarea"))) event.preventDefault();
    });
    // Each tile's size, so that the world knows which side is longer when
    // it splits one (#207).
    this.sizes = typeof ResizeObserver === "function"
      ? new ResizeObserver((entries) => {
        for (const entry of entries) {
          const id = Number(entry.target.dataset.id);
          const box = entry.contentRect;
          this.post(print([kw("resize"), kw("target"), id,
                           kw("width"), Math.round(box.width), kw("height"), Math.round(box.height)]));
        }
      })
      : null;
  }

  // A pointer pressed or let go over a record: the world is told, with the
  // innermost record under it. Not in an editor, whose clicks place the
  // caret and are the browser's (decision 5), and not on a button, which
  // sends a click of its own. A press in a tile gives the tile the focus,
  // so that its keys come to it.
  pointer(action, event) {
    if (action !== "move") this.lastPointer = { x: event.clientX, y: event.clientY };
    if (event.target.closest && event.target.closest("textarea, button")) return;
    const element = event.target.closest ? event.target.closest("[data-id]") : null;
    if (!element) return;
    if (action === "down") {
      const tile = element.closest(".q-tile");
      if (tile && document.activeElement !== tile) tile.focus({ preventScroll: true });
    }
    let x, y;
    const svg = element instanceof SVGElement ? (element.ownerSVGElement ?? element) : null;
    if (svg && svg.getScreenCTM && svg.getScreenCTM()) {
      const point = svg.createSVGPoint();
      point.x = event.clientX;
      point.y = event.clientY;
      const local = point.matrixTransform(svg.getScreenCTM().inverse());
      x = local.x;
      y = local.y;
    } else {
      const box = element.getBoundingClientRect();
      x = event.clientX - box.left;
      y = event.clientY - box.top;
    }
    const round = (n) => Math.round(n * 100) / 100;
    this.post(pointerEvent(Number(element.dataset.id), action, round(x), round(y), event));
  }

  // While some viewer on the page draws every frame (its record says
  // `:every-frame`), a frame event goes to the world at each of the
  // browser's animation frames, and none when none does (#148).
  animate() {
    const wanted = () => [...this.model.nodes.values()].some(
      (node) => node.kind === "tile" && node.props["every-frame"] && node.dom && node.dom.isConnected);
    if (this.animating || !wanted()) return;
    this.animating = true;
    let last = null;
    const tick = (time) => {
      if (!wanted()) {
        this.animating = false;
        return;
      }
      const seconds = last === null ? 0 : (time - last) / 1000;
      last = time;
      this.post(frameEvent(Math.round(seconds * 10000) / 10000));
      requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  }

  change(what, node, other) {
    switch (what) {
      case "reset":
      case "layout":
        // Taken off the page first, so that a viewer the new layout keeps
        // is found detached and gives back its own element: built while
        // the old tree was still attached, every viewer was made again,
        // and its scroll position, selection and undo history with it.
        this.root.replaceChildren();
        this.root.append(this.element(node));
        break;
      case "add": {
        const parent = this.contents(node.parent);
        if (!parent) return;
        const element = this.element(node);
        if (other && other.dom && outer(other).parentNode === parent) parent.insertBefore(element, outer(other));
        else parent.append(element);
        break;
      }
      case "replace":
        if (other.dom) outer(other).replaceWith(this.element(node));
        break;
      case "remove":
        if (node.dom) outer(node).remove();
        break;
      case "append-text":
        // The element holds the text and nothing else, so the new
        // characters are added to it; its look is in its classes.
        if (node.dom) node.dom.append(other);
        break;
      case "set":
        this.update(node, other);
        break;
      case "theme":
        this.applyTheme();
        break;
      case "focus":
        if (node.dom && node.kind === "editor") {
          // The caret where the world put it, or else at the end (#150).
          node.dom.focus();
          const text = node.dom.value;
          const start = typeof node.props.start === "number" ? toUnits(text, node.props.start) : text.length;
          const end = typeof node.props.end === "number" ? toUnits(text, node.props.end) : start;
          node.dom.setSelectionRange(start, end);
        } else if (node.dom && node.kind === "tile") {
          node.dom.focus({ preventScroll: true });
        } else if (node.dom) {
          node.dom.scrollIntoView({ block: "nearest" });
        }
        break;
      case "upload":
        this.chooseFile();
        break;
      case "host":
        if (this.host) this.host(node, other);
        break;
      case "download":
        this.saveFile(node, other);
        break;
    }
  }

  // The browser lets a page read a file only one the person chose, and
  // write one only as a download: these two are a browser world's only way
  // to the person's own disk (#257, #306). The file's text is read as UTF-8.
  chooseFile() {
    if (typeof document === "undefined") return;
    const input = Object.assign(document.createElement("input"), { type: "file" });
    input.onchange = async () => {
      const file = input.files && input.files[0];
      if (!file) return;
      this.post(print([kw("upload"), kw("name"), file.name, kw("text"), await file.text()]));
    };
    input.click();
  }

  // CONTENTS is a file's text, or an archive's bytes.
  saveFile(name, contents,
           type = typeof contents === "string" ? "text/plain;charset=utf-8" : "application/zip") {
    if (typeof document === "undefined") return;
    const url = URL.createObjectURL(new Blob([contents], { type }));
    const link = Object.assign(document.createElement("a"), { href: url, download: name });
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  }

  // The theme as a variable for each ink, set on the page's root element
  // to its light or dark colour, and style rules for the classes the
  // records name (`q-ink-coral`, `q-fill-coral`, `q-role-note`). The world
  // sent colours and looks as data; only here do they become CSS
  // (docs/display.md, decision 3). The variables are set with
  // `setProperty`, which takes a value and nothing else, and the rules hold
  // only names made by `className`, so nothing the world sends is ever
  // written into the sheet as CSS (#237). Until then the colours were
  // written into it as text, and a theme could add any rule to the page.
  applyTheme() {
    if (typeof document === "undefined") return;
    let sheet = document.getElementById("q-theme");
    if (!sheet) {
      sheet = document.createElement("style");
      sheet.id = "q-theme";
      document.head.append(sheet);
    }
    // `:auto` follows what the person's system prefers, as it changes.
    if (!this.prefersDark && typeof window !== "undefined" && window.matchMedia) {
      this.prefersDark = window.matchMedia("(prefers-color-scheme: dark)");
      this.prefersDark.addEventListener("change", () => this.applyTheme());
    }
    const scheme = this.model.theme.scheme;
    const dark = scheme === "dark" || (scheme !== "light" && !!this.prefersDark?.matches);
    const root = document.documentElement;
    root.style.colorScheme = scheme === "dark" || scheme === "light" ? scheme : "";
    const variables = new Set();
    const rules = [];
    for (const [ink, colours] of this.model.theme.inks) {
      const n = className(ink);
      variables.add(`--q-${n}`);
      root.style.setProperty(`--q-${n}`, dark ? colours.dark : colours.light);
      rules.push(`.q-ink-${n} { color: var(--q-${n}); }`,
                 `.q-fill-${n} { fill: var(--q-${n}); }`,
                 `.q-stroke-${n} { stroke: var(--q-${n}); fill: none; stroke-width: 1; }`,
                 `.q-drawn-text.q-stroke-${n} { fill: var(--q-${n}); stroke: none; }`);
    }
    const sizes = { small: "12px", large: "17px", huge: "24px" };
    for (const [role, look] of this.model.theme.roles) {
      const css = [];
      if (look.ink instanceof Sym) css.push(`color: var(--q-${className(look.ink.name)})`);
      if (look.size instanceof Sym && sizes[look.size.name]) css.push(`font-size: ${sizes[look.size.name]}`);
      if (look.face instanceof Sym) {
        if (look.face.name.includes("italic")) css.push("font-style: italic");
        if (look.face.name.includes("bold")) css.push("font-weight: 600");
      }
      const decoration = look.decoration instanceof Sym ? look.decoration.name : null;
      if (decoration === "strike") css.push("text-decoration: line-through", "opacity: 0.6");
      if (decoration === "bar") {
        css.push("display: block", "border-left: 2px solid var(--q-rule)", "padding-left: 8px");
      }
      rules.push(`.q-role-${className(role)} { ${css.join("; ")} }`);
    }
    // An ink the theme no longer has goes back to the page's own colour.
    for (const old of this.themeVariables ?? []) {
      if (!variables.has(old)) root.style.removeProperty(old);
    }
    this.themeVariables = variables;
    sheet.textContent = rules.join("\n");
  }

  // Where a node's children go: into its own element.
  contents(node) {
    if (!node || !node.dom) return null;
    return node.dom;
  }

  // Is NODE drawn inside a picture, where it must be SVG?
  inPicture(node) {
    for (let p = node.parent; p; p = p.parent) {
      if (p.kind === "drawing") return true;
      if (p.kind !== "group" && p.kind !== "presentation") return false;
    }
    return false;
  }

  // The handle in the gap between parts I-1 and I of SPLIT, whose elements
  // are CHILDREN (#337). The page moves the boundary as the pointer moves,
  // with no round trip to the world: a drag is dozens of moves a second,
  // and each event the world takes is followed by redisplay. When the
  // pointer is let go the world is told every part's size, which it keeps
  // as the split's weights, naming the split by the first tile of each of
  // its parts, since a split has no number of its own.
  splitter(split, children, i) {
    const handle = document.createElement("div");
    const vertical = split.direction === "vertical";
    handle.className = "q-splitter";
    handle.setAttribute("role", "separator");
    handle.setAttribute("aria-orientation", vertical ? "horizontal" : "vertical");
    handle.addEventListener("pointerdown", (event) => {
      if (event.button !== 0) return;
      event.preventDefault();
      const along = (element) => {
        const box = element.getBoundingClientRect();
        return vertical ? box.height : box.width;
      };
      // For the drag every part's weight is its size in pixels, so that
      // only the two beside the handle move.
      const sizes = children.map(along);
      children.forEach((child, k) => { child.style.flex = `${sizes[k]} 1 0`; });
      const start = vertical ? event.clientY : event.clientX;
      const pair = sizes[i - 1] + sizes[i];
      const least = Math.min(LEAST_PART, pair / 2);
      let before = sizes[i - 1];
      let dragged = false;
      const move = (moved) => {
        dragged = true;
        const shift = (vertical ? moved.clientY : moved.clientX) - start;
        before = Math.min(pair - least, Math.max(least, sizes[i - 1] + shift));
        children[i - 1].style.flex = `${before} 1 0`;
        children[i].style.flex = `${pair - before} 1 0`;
      };
      const end = () => {
        handle.removeEventListener("pointermove", move);
        handle.removeEventListener("pointerup", end);
        handle.removeEventListener("pointercancel", end);
        handle.classList.remove("q-dragging");
        // A press let go where it was moves nothing, and the world is not
        // told: the parts go back to the weights they had.
        if (!dragged) {
          children.forEach((child, k) => { child.style.flex = `${split.parts[k].weight} 1 0`; });
          return;
        }
        sizes[i - 1] = before;
        sizes[i] = pair - before;
        const weights = sizes.map((size) => Math.max(1, Math.round(size)));
        split.parts.forEach((part, k) => { part.weight = weights[k]; });
        children.forEach((child, k) => { child.style.flex = `${weights[k]} 1 0`; });
        const tiles = split.parts.map((part) => {
          const first = this.model.viewers(part.node)[0];
          return first ? first.id : null;
        });
        if (tiles.every((id) => typeof id === "number")) {
          this.post(print([kw("split-sizes"), kw("tiles"), tiles, kw("sizes"), weights]));
        }
      };
      handle.setPointerCapture(event.pointerId);
      handle.classList.add("q-dragging");
      handle.addEventListener("pointermove", move);
      handle.addEventListener("pointerup", end);
      handle.addEventListener("pointercancel", end);
    });
    return handle;
  }

  element(node) {
    if (!node) return document.createElement("div");
    if (node.kind === "split") {
      const div = document.createElement("div");
      div.className = `q-split q-${className(node.direction)}`;
      const children = [];
      node.parts.forEach((part, i) => {
        const child = this.element(part.node);
        // A weight of 0 is as high as the contents, as the command line is.
        child.style.flex = part.weight === 0 ? "none" : `${part.weight} 1 0`;
        // Between two parts that share the space, a handle to drag (#337).
        if (i > 0 && part.weight !== 0 && node.parts[i - 1].weight !== 0) {
          div.append(this.splitter(node, children, i));
        }
        children.push(child);
        div.append(child);
      });
      return div;
    }
    if (node.dom && node.kind === "tile" && node.dom.isConnected === false && node.children.length) {
      // A tile the layout moved keeps its element, and so its contents.
      return node.dom;
    }
    let element;
    switch (node.kind) {
      case "tile": {
        element = document.createElement("section");
        // A tile with the focus is sent the keys its viewer's commands
        // announce (`:keys`), and a viewer with a method for `key-down` or
        // `key-up` (`:events`) every key as it goes down and up, unless an
        // editor in it has the focus, whose own keys are its key table's
        // (#148, #206, #242). A key held with Meta or Control is left to the
        // browser even then, so its shortcuts still work (#241).
        element.tabIndex = -1;
        // The viewer's minimum size (`:minimum-size`, logical pixels, which
        // are CSS pixels): a split then shrinks the tile beside it.
        const least = node.props["minimum-size"];
        if (Array.isArray(least) && least.length === 2) {
          element.style.minWidth = `${least[0]}px`;
          element.style.minHeight = `${least[1]}px`;
        }
        const key = (kind) => (event) => {
          // Enter or Space on a button is the browser's: it presses it.
          if (event.target.closest("button") && (event.key === "Enter" || event.key === " ")) return;
          const area = event.target.closest("textarea");
          if (area) {
            // From inside an editor only a function key comes on to the
            // tile, one the editor did not take: F6 to the next tile (#241);
            // and from a field of one line, Enter and Escape, to which a
            // form's Save and Cancel are bound (#302).
            const passed = (/^F\d+$/.test(event.key) && !event.defaultPrevented)
              || (area.singleLine && (event.key === "Enter" || event.key === "Escape"));
            if (kind === "key-down" && passed && wantsKey(node.props.keys, event)) {
              event.preventDefault();
              this.post(keyEvent(node.id, event));
            }
            return;
          }
          if (wantsEvent(node, kind) && !event.metaKey && !event.ctrlKey) {
            event.preventDefault();
            this.post(keyEvent(node.id, event, null, kind));
          } else if (kind === "key-down" && wantsKey(node.props.keys, event)) {
            event.preventDefault();
            this.post(keyEvent(node.id, event));
          }
        };
        element.addEventListener("keydown", key("key-down"));
        element.addEventListener("keyup", key("key-up"));
        if (this.sizes) this.sizes.observe(element);
        break;
      }
      case "frame":
        element = document.createElement("header");
        break;
      case "viewer":
        element = document.createElement("div");
        break;
      case "button":
        element = document.createElement("button");
        element.type = "button";
        element.addEventListener("click", () => {
          this.post(print([kw("click"), kw("target"), node.id]));
        });
        break;
      case "dialog":
        // A question over its tile (#303). Escape is the last button,
        // Cancel, and goes no further, where the tile's commands are.
        element = document.createElement("div");
        element.addEventListener("keydown", (event) => {
          if (event.key !== "Escape") return;
          event.preventDefault();
          event.stopPropagation();
          const last = node.children.filter((c) => c.kind === "button").at(-1);
          if (last) this.post(print([kw("click"), kw("target"), last.id]));
        });
        break;
      case "menu":
      case "completions":
        // Where the pointer was, or under a place in an editor's text when
        // the world says (`:anchor`): a completion list, or the choice of a
        // name's definitions (#201, #203).
        element = document.createElement("div");
        if (Array.isArray(node.props.anchor)) {
          const box = element;
          queueMicrotask(() => this.placeAt(box, node.props.anchor));
        } else {
          element.style.left = `${this.lastPointer.x}px`;
          element.style.top = `${this.lastPointer.y}px`;
        }
        break;
      case "presentation":
        if (this.inPicture(node)) {
          element = document.createElementNS(SVG, "g");
        } else {
          // Dragged into an editor, the world writes its object there
          // (#210). The browser drags HTML elements only, so a
          // presentation in a drawing is not draggable yet.
          element = document.createElement("span");
          // Reachable by Tab, so that the menu key can open its menu (#241).
          element.tabIndex = 0;
          element.draggable = true;
          element.addEventListener("dragstart", (event) => {
            event.stopPropagation();
            event.dataTransfer.setData(DRAGGED, String(node.id));
            event.dataTransfer.effectAllowed = "copy";
          });
        }
        break;
      case "block":
        element = document.createElement("div");
        break;
      // A piece of output that `updating-output` can put back unchanged
      // (#299). It has no box of its own, so a table row inside one is
      // still the table's row.
      case "output":
        element = document.createElement("span");
        element.style.display = "contents";
        break;
      // A table is the browser's, which sizes each column to its widest
      // cell (#301): the world does not measure text.
      case "table":
        element = document.createElement("table");
        break;
      case "row":
        element = document.createElement("tr");
        break;
      case "cell":
        element = document.createElement("td");
        break;
      case "text":
        element = document.createElement("span");
        break;
      case "editor":
        element = this.editor(node);
        break;
      case "drawing":
        element = document.createElementNS(SVG, "svg");
        break;
      case "group":
        element = document.createElementNS(SVG, "g");
        break;
      case "shape":
        element = document.createElementNS(SVG, SHAPES[node.props.type?.name] ?? "g");
        break;
      default:
        // A kind this page does not know: its children, plainly.
        element = document.createElement("span");
    }
    node.dom = element;
    element.dataset.id = node.id;
    this.style(node);
    if (node.kind === "text") element.textContent = node.text;
    const contents = this.contents(node);
    if (contents && node.kind !== "editor") {
      for (const child of node.children) contents.append(this.element(child));
    }
    return outer(node);
  }

  editor(node) {
    const area = document.createElement("textarea");
    area.spellcheck = false;
    area.rows = 1;
    area.value = node.props.text ?? "";
    area.singleLine = !!node.props["single-line"];
    area.addEventListener("input", () => {
      // A field of one line keeps none, though one may be pasted (#302).
      if (area.singleLine && area.value.includes("\n")) area.value = area.value.replace(/\n/g, " ");
      if (area.margin) {
        const [start, end] = area.selectionBefore ?? [Infinity, 0];
        area.margin = shiftMargin(area.margin, node.props.text ?? "", area.value,
                                  start, end, area.selectionStart);
      }
      area.selectionBefore = null;
      node.props.text = area.value;
      this.fit(area);
      this.drawMarks(area);
      this.report(node, area);
    });
    // Where the selection was before an edit, which tells the margin where
    // the edit was (`shiftMargin`).
    area.addEventListener("beforeinput", () => {
      area.selectionBefore = [area.selectionStart, area.selectionEnd];
    });
    area.addEventListener("keydown", (event) => {
      // An Enter that confirms an input method's composition is the
      // browser's, as the rest of input methods are (decision 5).
      if (event.isComposing || event.keyCode === 229) return;
      // A field of one line takes no new line (#302): Enter goes on to its
      // tile, where a form's Save may be bound to it.
      if (area.singleLine && event.key === "Enter") {
        event.preventDefault();
        return;
      }
      // Tab is the world's in a Lisp editor (completion), so Escape and
      // then Tab leaves the editor, as the browser's Tab would (#241, WCAG
      // 2.1.2). A modifier on its own, the Shift of Shift-Tab, keeps the
      // Escape.
      if (event.key === "Tab" && area.escaped) {
        area.escaped = false;
        return;
      }
      if (!["Shift", "Control", "Alt", "Meta"].includes(event.key)) area.escaped = event.key === "Escape";
      if (wantsKey(node.props.keys, event, area)) {
        event.preventDefault();
        this.post(keyEvent(node.id, event, area));
      }
    });
    // A presentation dropped here goes in at the caret, written by the
    // world, which alone has the object.
    area.addEventListener("dragover", (event) => {
      if (event.dataTransfer.types.includes(DRAGGED)) {
        event.preventDefault();
        event.dataTransfer.dropEffect = "copy";
      }
    });
    area.addEventListener("drop", (event) => {
      const id = Number(event.dataTransfer.getData(DRAGGED));
      if (!id) return;
      event.preventDefault();
      area.focus();
      this.post(print([kw("drop"), kw("target"), node.id, kw("source"), id,
                       kw("start"), toCharacters(area.value, area.selectionStart)]));
    });
    if (node.props.syntax) this.lispEditor(node, area);
    if (node.props.margin !== undefined) this.setMargin(area, node.props.margin);
    queueMicrotask(() => {
      this.fit(area);
      // The margin's labels are placed by where its lines fall, known only
      // once the editor is on the page.
      if (area.margin) this.drawMarks(area);
    });
    return area;
  }

  // Give a Lisp editor its margin (#334): a column at its left, where each
  // label is drawn level with the line its stretch starts on. The labels
  // are placed by the layer that draws the text (`drawMarks`), which wraps
  // as the text does, and placed again when the editor's width changes.
  setMargin(area, margin) {
    if (!area.marksLayer) return;
    if (!area.marginBox) {
      const box = document.createElement("div");
      box.className = "q-margin";
      box.setAttribute("aria-hidden", "true");
      area.box.classList.add("q-has-margin");
      area.box.prepend(box);
      area.marginBox = box;
      if (typeof ResizeObserver !== "undefined") {
        // A wider or narrower tile wraps the text afresh: the editor's
        // height and the labels' places change with it.
        new ResizeObserver(() => {
          this.fit(area);
          this.drawMarks(area);
        }).observe(area);
      }
    }
    area.margin = marginOf(area.value, margin);
    this.drawMarks(area);
  }

  // Each label of AREA's margin level with ANCHORS, the empty spans the
  // layer put where each stretch starts, marked when its stretch was
  // changed here or taken out.
  placeMargin(area, anchors) {
    const box = area.marginBox;
    const states = marginStates(area.margin, area.value);
    const labels = [];
    area.margin.forEach((m, i) => {
      const anchor = anchors.get(m.at);
      if (!m.label || !anchor) return;
      const label = document.createElement("div");
      label.textContent = m.label;
      label.title = m.label;
      if (states[i]) label.className = `q-margin-${states[i]}`;
      label.style.top = `${anchor.offsetTop}px`;
      labels.push(label);
    });
    box.replaceChildren(...labels);
  }

  // An editor that holds Lisp (#202, #203): a layer behind the text area
  // draws the text with its delimiters marked, and the text area, its own
  // text transparent, stays what you type into, with the browser's caret,
  // selection, undo and input methods. Early web code editors worked this
  // way; the two must line up exactly, so they share font, padding and
  // wrapping, and the marks are bold only in a monospace font, where bold
  // is as wide as regular.
  lispEditor(node, area) {
    const box = document.createElement("div");
    box.className = "q-editor-box";
    const layer = document.createElement("div");
    layer.className = "q-marks";
    layer.setAttribute("aria-hidden", "true");
    box.append(layer, area);
    area.box = box;
    area.marksLayer = layer;
    area.syntax = prepare(plist(node.props.syntax));
    area.hovering = null;
    const redraw = () => this.drawMarks(area);
    for (const name of ["keyup", "pointerup", "focus", "blur", "select"]) area.addEventListener(name, redraw);
    // While Cmd (Ctrl off a Mac) is held, the name under the pointer is
    // underlined like a link; a click then opens it.
    const unhover = () => {
      if (area.hovering) {
        area.hovering = null;
        area.style.cursor = "";
        this.drawMarks(area);
      }
    };
    area.addEventListener("mousemove", (event) => (linkKey(event) ? this.hover(area, event) : unhover()));
    area.addEventListener("mouseleave", unhover);
    area.addEventListener("keyup", (event) => { if (!linkKey(event)) unhover(); });
    area.addEventListener("click", (event) => {
      if (!linkKey(event)) return;
      event.preventDefault();
      unhover();
      this.post(pointEvent(node.id, area));
    });
    this.drawMarks(area);
  }

  // Draw a Lisp editor's text into its layer, the marked characters in
  // spans: delimiters with no partner, the pair at the caret while the
  // editor has the focus and nothing is selected, and the name being
  // hovered over.
  drawMarks(area, probe = null) {
    const layer = area.marksLayer;
    if (!layer) return null;
    const text = area.value;
    const focused = typeof document !== "undefined" && document.activeElement === area
      && area.selectionStart === area.selectionEnd;
    const found = marks(text, area.syntax, focused ? area.selectionStart : null);
    const kinds = new Map();
    for (const at of found.unmatched) kinds.set(at, "q-mark-unmatched");
    for (const at of found.matched) kinds.set(at, "q-mark-matched");
    const cuts = new Set([0, text.length]);
    for (const at of kinds.keys()) { cuts.add(at); cuts.add(at + 1); }
    const hover = area.hovering;
    if (hover) { cuts.add(hover[0]); cuts.add(hover[1]); }
    if (probe !== null) cuts.add(probe);
    // An empty span where each stretch of the margin starts, which takes
    // no room and so cannot change how the text wraps.
    const margin = area.margin ?? [];
    for (const m of margin) cuts.add(m.at);
    const starts = new Set(margin.map((m) => m.at));
    const anchors = new Map();
    const places = [...cuts].filter((at) => at >= 0 && at <= text.length).sort((a, b) => a - b);
    const parts = [];
    let probeElement = null;
    for (let i = 0; i < places.length; i += 1) {
      const a = places[i];
      if (a === probe) {
        probeElement = document.createElement("span");
        probeElement.textContent = "\u200b";
        parts.push(probeElement);
      }
      if (starts.has(a) && !anchors.has(a)) {
        const anchor = document.createElement("span");
        anchors.set(a, anchor);
        parts.push(anchor);
      }
      if (i + 1 >= places.length) break;
      const b = places[i + 1];
      const piece = text.slice(a, b);
      const classes = [];
      if (b === a + 1 && kinds.has(a)) classes.push(kinds.get(a));
      if (hover && a >= hover[0] && b <= hover[1]) classes.push("q-mark-link");
      if (classes.length === 0) {
        parts.push(document.createTextNode(piece));
      } else {
        const span = document.createElement("span");
        span.className = classes.join(" ");
        span.textContent = piece;
        parts.push(span);
      }
    }
    layer.replaceChildren(...parts);
    if (area.marginBox) this.placeMargin(area, anchors);
    return probeElement;
  }

  // The name under the pointer, underlined.
  hover(area, event) {
    const at = this.unitAtPoint(area, event.clientX, event.clientY);
    const range = at === null ? null
      : nameAround(area.value, area.syntax, at) ?? nameAround(area.value, area.syntax, at - 1);
    const same = (a, b) => (a === b) || (a && b && a[0] === b[0] && a[1] === b[1]);
    if (same(range, area.hovering)) return;
    area.hovering = range;
    area.style.cursor = range ? "pointer" : "";
    this.drawMarks(area);
  }

  // The place in a Lisp editor's text under a point of the screen, found
  // in its layer, which has the same text in the same places.
  unitAtPoint(area, x, y) {
    const layer = area.marksLayer;
    area.style.pointerEvents = "none";
    layer.style.pointerEvents = "auto";
    let node = null;
    let offset = 0;
    if (document.caretPositionFromPoint) {
      const p = document.caretPositionFromPoint(x, y);
      if (p) { node = p.offsetNode; offset = p.offset; }
    } else if (document.caretRangeFromPoint) {
      const r = document.caretRangeFromPoint(x, y);
      if (r) { node = r.startContainer; offset = r.startOffset; }
    }
    area.style.pointerEvents = "";
    layer.style.pointerEvents = "";
    if (!node || !layer.contains(node)) return null;
    let total = 0;
    const walker = document.createTreeWalker(layer, NodeFilter.SHOW_TEXT);
    for (let t = walker.nextNode(); t; t = walker.nextNode()) {
      if (t === node) return total + offset;
      total += t.length;
    }
    return null;
  }

  // Put ELEMENT, a list or a menu, under the place ANCHOR names: `(editor
  // place)`, the place in characters. Above it, if there is no room below.
  placeAt(element, anchor) {
    const editor = this.model.nodes.get(anchor[0]);
    const area = editor && editor.dom;
    if (!area) return;
    let top;
    let bottom;
    let left;
    const probe = area.marksLayer ? this.drawMarks(area, toUnits(area.value, anchor[1])) : null;
    if (probe) {
      const r = probe.getBoundingClientRect();
      ({ top, bottom, left } = r);
      this.drawMarks(area);
    } else {
      ({ top, bottom, left } = area.getBoundingClientRect());
    }
    element.style.left = `${Math.max(0, left)}px`;
    const height = element.getBoundingClientRect().height;
    element.style.top = `${bottom + height > window.innerHeight && top > height ? top - height : bottom}px`;
  }

  // Tell the world what editor NODE's text is now, and where its caret is.
  report(node, area) {
    this.post(reportEdit(node, area.value, area.selectionStart, area.selectionEnd, this.model.protocol));
  }

  // A Stop throws away the reports the world has not read, so the next one
  // from each editor is of its whole text (#309).
  forgetReports() {
    for (const node of this.model.nodes.values()) node.sent = undefined;
  }

  // An editor is as tall as its text.
  fit(area) {
    area.style.height = "auto";
    area.style.height = `${area.scrollHeight}px`;
  }

  update(node, name) {
    const element = node.dom;
    if (!element) return;
    if (node.kind === "text" && name === "text") {
      element.textContent = node.text;
    } else if (node.kind === "editor" && name === "edit") {
      // The world changed a range of the text; the caret moves with it, and
      // the world is told the text the page ends with.
      const edit = node.lastEdit;
      if (edit && edit.applied) {
        const shift = (at) => (at >= edit.to ? at + edit.length - (edit.to - edit.from)
          : at > edit.from ? edit.from + edit.length : at);
        const [start, end] = [element.selectionStart, element.selectionEnd];
        element.value = node.props.text;
        this.fit(element);
        if (document.activeElement === element) element.setSelectionRange(shift(start), shift(end));
        if (element.margin) {
          element.margin = shiftMarginBy(element.margin, edit.from, edit.to, edit.length);
        }
        this.drawMarks(element);
      }
      this.report(node, element);
    } else if (node.kind === "editor" && name === "report") {
      this.report(node, element);
    } else if (node.kind === "editor" && (name === "text" || name === "start" || name === "end")) {
      const text = node.props.text ?? "";
      if (element.value !== text) {
        element.value = text;
        this.fit(element);
      }
      if (typeof node.props.start === "number" && document.activeElement === element) {
        element.setSelectionRange(
          toUnits(text, node.props.start),
          toUnits(text, node.props.end ?? node.props.start));
      }
      this.drawMarks(element);
    } else if (node.kind === "editor" && name === "margin") {
      this.setMargin(element, node.props.margin);
    } else if (node.kind === "button" && name === "label") {
      element.textContent = node.props.label ?? "";
    } else {
      this.style(node);
    }
  }

  // A picture's box, a group's transformation, a shape's geometry: SVG's
  // own attributes, which take the world's numbers as they are
  // (docs/design.md, *Coordinates*).
  geometry(node) {
    const e = node.dom;
    const p = node.props;
    const set = (name, value) => (value === undefined || value === null
      ? e.removeAttribute(name) : e.setAttribute(name, String(value)));
    if (node.kind === "drawing") {
      set("viewBox", `0 0 ${p.width} ${p.height}`);
      const scale = p.scale instanceof Sym ? p.scale.name : null;
      set("preserveAspectRatio", scale === "stretch" ? "none" : "xMidYMid meet");
      set("width", scale ? null : p.width);
      set("height", scale ? null : p.height);
      e.setAttribute("class", `q-drawing q-drawing-${scale ? className(scale) : "fixed"}`);
      if (scale === "fit") e.style.aspectRatio = `${p.width} / ${p.height}`;
      return;
    }
    if (node.kind === "group") {
      set("transform", Array.isArray(p.transform) ? `matrix(${p.transform.join(" ")})` : null);
      return;
    }
    const points = Array.isArray(p.points) ? p.points : [];
    switch (p.type?.name) {
      case "rectangle":
        set("x", p.x); set("y", p.y); set("width", p.width); set("height", p.height);
        set("rx", p["corner-radius"]);
        break;
      case "ellipse":
        set("cx", p.cx); set("cy", p.cy); set("rx", p.rx); set("ry", p.ry);
        break;
      case "line":
        set("x1", points[0]); set("y1", points[1]); set("x2", points[2]); set("y2", points[3]);
        break;
      case "polyline":
      case "polygon": {
        const pairs = [];
        for (let i = 0; i + 1 < points.length; i += 2) pairs.push(`${points[i]},${points[i + 1]}`);
        set("points", pairs.join(" "));
        break;
      }
      case "text":
        set("x", p.x); set("y", p.y);
        set("text-anchor", { center: "middle", end: "end" }[p.align?.name] ?? "start");
        e.textContent = p.text ?? "";
        break;
    }
    set("stroke-width", p["line-thickness"]);
  }

  // Classes from a node's style and ink, never CSS from the world.
  style(node) {
    const element = node.dom;
    if (node.kind === "drawing" || node.kind === "group" || node.kind === "shape") {
      return this.shapeStyle(node);
    }
    if (element instanceof SVGElement) {
      element.setAttribute("class", `q-${className(node.kind)}`);
      return;
    }
    const classes = [`q-${className(node.kind)}`];
    const style = node.props.style;
    if (Array.isArray(style)) {
      const [family, face, size] = style;
      if (family instanceof Sym) classes.push(`q-family-${className(family.name)}`);
      if (face instanceof Sym) classes.push(`q-face-${className(face.name)}`);
      if (size instanceof Sym) classes.push(`q-size-${className(size.name)}`);
    }
    if (node.props.ink instanceof Sym) classes.push(`q-ink-${className(node.props.ink.name)}`);
    if (node.props.layout instanceof Sym) classes.push(`q-layout-${className(node.props.layout.name)}`);
    // A property the theme has a role for is drawn in that role's look.
    for (const role of this.model.theme.roles.keys()) {
      if (node.props[role]) classes.push(`q-role-${className(role)}`);
    }
    if (node.kind === "editor") element.readOnly = !!node.props.readonly;
    // A field's hint while it is empty, its one line, and whether what it
    // holds was not accepted (#302).
    if (node.kind === "editor") {
      element.placeholder = node.props.placeholder ?? "";
      element.singleLine = !!node.props["single-line"];
      if (node.props.invalid) classes.push("q-invalid");
    }
    if (node.props.complaint) classes.push("q-complaint");
    if (node.kind === "editor") classes.push("q-editor");
    if (node.kind === "text" && node.props.title) classes.push("q-title");
    if (node.props.selected) classes.push("q-selected");
    if (node.kind === "table") this.tableStyle(node, element, classes);
    if (node.kind === "cell") this.cellStyle(node, element);
    element.className = classes.join(" ");
    if (node.kind === "button") {
      element.textContent = node.props.label ?? "";
      element.disabled = !node.props.enabled;
      // Why it does not apply, shown when the pointer rests on it (#302).
      element.title = node.props.why ?? "";
    }
    this.describe(node, element);
  }

  // A table's spacing (#301), in the world's logical pixels; unset, the
  // page's own. Its cells are padded by it on the right and below, all but
  // the last column and row, so the table's edges stay where its box is.
  tableStyle(node, element, classes) {
    const p = node.props;
    element.style.setProperty("--q-x-spacing", pixels(p["x-spacing"]));
    element.style.setProperty("--q-y-spacing", pixels(p["y-spacing"]));
    if (p["equalize-column-widths"]) classes.push("q-equal");
  }

  // A cell's alignment, CLIM's names (`:center` is CSS's `middle` across),
  // and its least size.
  cellStyle(node, element) {
    const p = node.props;
    const name = (value) => (value instanceof Sym ? value.name : "");
    element.style.textAlign = { left: "left", center: "center", right: "right" }[name(p["align-x"])] ?? "";
    element.style.verticalAlign = {
      baseline: "baseline", top: "top", center: "middle", bottom: "bottom",
    }[name(p["align-y"])] ?? "";
    element.style.minWidth = pixels(p["min-width"]);
    // A table cell's height is the least it may be; `min-height` is
    // ignored on one.
    element.style.height = pixels(p["min-height"]);
  }

  // Tables whose columns are all as wide as the widest cell
  // (`:equalize-column-widths`), which a browser's table does not do by
  // itself: after each change their cells are measured afresh, each
  // given the widest one's width. Only such tables are measured, since a
  // measurement makes the browser lay the page out there and then.
  equalize() {
    if (typeof document === "undefined") return;
    for (const table of document.querySelectorAll("table.q-equal")) {
      const cells = [...table.rows].flatMap((row) => [...row.cells]);
      for (const cell of cells) cell.style.width = "";
      const widest = Math.max(0, ...cells.map((cell) => cell.getBoundingClientRect().width));
      for (const cell of cells) cell.style.width = `${widest}px`;
    }
  }

  // What assistive technology is told (#241): a tile is a region named by
  // its title, a menu a menu of items, a completion list a list box of
  // options, and what a form prints is a live region, read out as it
  // comes. Roles and names only; how each looks stays the CSS's.
  describe(node, element) {
    const parent = node.parent;
    if (node.kind === "tile") {
      element.setAttribute("role", "region");
      queueMicrotask(() => {
        const title = element.querySelector(".q-title");
        if (title) {
          if (!title.id) title.id = `q-title-${node.id}`;
          element.setAttribute("aria-labelledby", title.id);
        }
      });
    } else if (node.kind === "dialog") {
      element.setAttribute("role", "alertdialog");
      element.setAttribute("aria-modal", "true");
      queueMicrotask(() => {
        const title = element.querySelector(".q-title");
        if (title) {
          if (!title.id) title.id = `q-title-${node.id}`;
          element.setAttribute("aria-labelledby", title.id);
        }
      });
    } else if (node.kind === "menu") {
      element.setAttribute("role", "menu");
    } else if (node.kind === "completions") {
      element.setAttribute("role", "listbox");
    } else if (node.kind === "button" && parent && parent.kind === "menu") {
      element.setAttribute("role", "menuitem");
    } else if (node.kind === "presentation" && parent && parent.kind === "completions") {
      element.setAttribute("role", "option");
      element.setAttribute("aria-selected", node.props.selected ? "true" : "false");
    } else if (node.kind === "table" || node.kind === "row" || node.kind === "cell") {
      // A table drawn by CSS other than a table's loses these (#301).
      element.setAttribute("role", node.kind);
    }
    // A field not accepting what it holds is invalid, described by the
    // complaint under it (#302).
    if (node.props.complaint) element.id = `q-complaint-${node.id}`;
    if (node.kind === "editor") {
      if (node.props.invalid) {
        element.setAttribute("aria-invalid", "true");
        queueMicrotask(() => {
          const siblings = node.parent ? node.parent.children : [];
          const next = siblings[siblings.indexOf(node) + 1];
          if (next && next.props.complaint) element.setAttribute("aria-describedby", `q-complaint-${next.id}`);
        });
      } else {
        element.removeAttribute("aria-invalid");
        element.removeAttribute("aria-describedby");
      }
    }
    if (node.props.live) element.setAttribute("aria-live", "polite");
  }

  // A shape is filled with its ink, or, unfilled or a line, drawn in it.
  shapeStyle(node) {
    const element = node.dom;
    const p = node.props;
    const ink = className(p.ink instanceof Sym ? p.ink.name : "ink");
    const classes = [`q-${className(node.kind)}`];
    if (node.kind === "shape") {
      const type = p.type?.name;
      const line = type === "line" || type === "polyline";
      classes.push(!line && p.filled ? `q-fill-${ink}` : `q-stroke-${ink}`);
      if (type === "text") classes.push("q-drawn-text");
      const style = p.style;
      if (Array.isArray(style)) {
        const [family, face, size] = style;
        if (family instanceof Sym) classes.push(`q-family-${className(family.name)}`);
        if (face instanceof Sym) classes.push(`q-face-${className(face.name)}`);
        if (size instanceof Sym) classes.push(`q-size-${className(size.name)}`);
      }
    }
    element.setAttribute("class", classes.join(" "));
    this.geometry(node);
  }

  apply(text) {
    // What could not be read is asked for again, whole: `(:resend)` makes
    // the world send every record (#240). Once, until something is read
    // again, so that a world whose answer cannot be read either is not
    // asked for ever.
    if (this.model.applyText(text)) {
      this.resending = false;
    } else if (!this.resending) {
      this.resending = true;
      this.post(print([kw("resend")]));
    }
    this.equalize();
    if (typeof requestAnimationFrame === "function") this.animate();
  }
}

// A length the world gives in logical pixels, as CSS writes it; "" for
// none, which leaves the page's own.
function pixels(value) {
  return typeof value === "number" ? `${value}px` : "";
}

const SVG = "http://www.w3.org/2000/svg";
// The type a dragged presentation's number travels under.
const DRAGGED = "application/x-quokka-presentation";
const SHAPES = {
  rectangle: "rect", ellipse: "ellipse", line: "line", polyline: "polyline",
  polygon: "polygon", text: "text",
};

// The element a node is on the page as: an editor that holds Lisp is its
// text area inside a box with the layer of marks.
function outer(node) {
  return (node.dom && node.dom.box) || node.dom;
}
