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

import { readAll, print, isSym, kw, Sym } from "./sexp.js";

// ---------------------------------------------------------------------------
// The model

// A node: { kind, id, props, children, text, parent }. A split, which is
// layout and not a record, has kind "split", a direction and parts of
// { weight, node }. Each viewer is in a tile, whose frame (title and
// command bar) the world draws like anything else (#206).
// The display protocol this page knows (`%display-protocol` in the world).
const PROTOCOL = 2;

export class Model {
  constructor(observer = null) {
    this.nodes = new Map();
    this.root = null;
    this.focus = null;
    this.observer = observer;
    // The world's theme (#150): each ink's colours, light and dark, and the
    // looks of its roles, such as the listener's `:note`.
    this.theme = { inks: new Map(), roles: new Map() };
  }

  // Apply the text of what `take_messages` returned: any number of
  // `%display` batches, each a list of messages.
  applyText(text) {
    let batches;
    try {
      batches = readAll(text);
    } catch (error) {
      // Text the page cannot read at all. It is the world's mistake, and
      // what it said is lost; but a page that threw here stopped running
      // the world for good (#191), which is worse than a stale screen.
      console.error("cannot read what the world sent", error);
      return;
    }
    for (const batch of batches) {
      if (!Array.isArray(batch)) continue;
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
          if (name === "text" && node.kind === "text") node.text = value ?? "";
          else if (value === null) delete node.props[name];
          else node.props[name] = value;
          this.notify("set", node, name);
        }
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
        this.theme = { inks: new Map(), roles: new Map() };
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
      default:
        // A message this page does not know: from a newer world. Skipped.
        break;
    }
  }

  addInks(inks) {
    for (const ink of Array.isArray(inks) ? inks : []) {
      if (Array.isArray(ink) && ink[0] instanceof Sym && typeof ink[1] === "string") {
        this.theme.inks.set(ink[0].name, { light: ink[1], dark: typeof ink[2] === "string" ? ink[2] : ink[1] });
      }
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
      case "button":
        return node.props.enabled ? `{${node.props.label ?? ""}}` : `{-${node.props.label ?? ""}-}`;
      case "tile":
      case "viewer":
        return node.children.map((c) => this.dump(c)).join("");
      case "text":
        return struck(node.text);
      case "editor":
        return `[${node.props.text ?? ""}]`;
      case "drawing":
        return `<drawing ${node.props.width}x${node.props.height}: ${this.shapes(node)}>\n`;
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
export const toCharacters = (text, units) =>
  typeof units === "number" ? Array.from(text.slice(0, units)).length : units;
export const toUnits = (text, characters) =>
  typeof characters === "number"
    ? Array.from(text).slice(0, characters).join("").length
    : characters;

export const editEvent = (id, text, start, end) =>
  print([kw("edit"), kw("target"), id, kw("text"), text,
         kw("start"), toCharacters(text, start), kw("end"), toCharacters(text, end)]);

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
  return print([kw("pointer"), kw("target"), id, kw("action"), kw(action), kw("x"), x,
                kw("y"), y, kw("button"), event.button, kw("modifiers"), modifiersOf(event)]);
}

// A frame of the page's animation, and the seconds since the last (#148).
export function frameEvent(seconds) {
  return print([kw("frame"), kw("seconds"), seconds]);
}

// The name a key table uses for a key: "Enter", "Shift+Enter", "Meta+Enter".
export function keyName(event) {
  let name = "";
  if (event.ctrlKey) name += "Control+";
  if (event.altKey) name += "Alt+";
  if (event.shiftKey) name += "Shift+";
  if (event.metaKey) name += "Meta+";
  return name + event.key;
}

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
    root.addEventListener("pointerup", (event) => this.pointer("up", event));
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
    this.lastPointer = { x: event.clientX, y: event.clientY };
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
        if (other && other.dom && other.dom.parentNode === parent) parent.insertBefore(element, other.dom);
        else parent.append(element);
        break;
      }
      case "replace":
        if (other.dom) other.dom.replaceWith(this.element(node));
        break;
      case "remove":
        if (node.dom) node.dom.remove();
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
    }
  }

  // The theme as style rules: a variable for each ink, light and dark, and
  // the classes the records name (`q-ink-coral`, `q-fill-coral`,
  // `q-role-note`). The world sent colours and looks as data; only here do
  // they become CSS (docs/display.md, decision 3).
  applyTheme() {
    if (typeof document === "undefined") return;
    let sheet = document.getElementById("q-theme");
    if (!sheet) {
      sheet = document.createElement("style");
      sheet.id = "q-theme";
      document.head.append(sheet);
    }
    const name = (ink) => ink.toLowerCase().replace(/[^a-z0-9_-]/g, "_");
    const light = [];
    const dark = [];
    const rules = [];
    for (const [ink, colours] of this.model.theme.inks) {
      const n = name(ink);
      light.push(`--q-${n}: ${colours.light};`);
      dark.push(`--q-${n}: ${colours.dark};`);
      rules.push(`.q-ink-${n} { color: var(--q-${n}); }`,
                 `.q-fill-${n} { fill: var(--q-${n}); }`,
                 `.q-stroke-${n} { stroke: var(--q-${n}); fill: none; stroke-width: 1; }`,
                 `.q-drawn-text.q-stroke-${n} { fill: var(--q-${n}); stroke: none; }`);
    }
    const sizes = { small: "12px", large: "17px", huge: "24px" };
    for (const [role, look] of this.model.theme.roles) {
      const css = [];
      if (look.ink instanceof Sym) css.push(`color: var(--q-${name(look.ink.name)})`);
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
      rules.push(`.q-role-${name(role)} { ${css.join("; ")} }`);
    }
    sheet.textContent = `:root { ${light.join(" ")} }\n`
      + `@media (prefers-color-scheme: dark) { :root { ${dark.join(" ")} } }\n`
      + rules.join("\n");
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

  element(node) {
    if (!node) return document.createElement("div");
    if (node.kind === "split") {
      const div = document.createElement("div");
      div.className = `q-split q-${node.direction}`;
      for (const part of node.parts) {
        const child = this.element(part.node);
        // A weight of 0 is as high as the contents, as the command line is.
        child.style.flex = part.weight === 0 ? "none" : `${part.weight} 1 0`;
        div.append(child);
      }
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
        // announce (`:keys`), and a viewer that asks for every key
        // (`:raw-keys`) each as it goes down and up, unless an editor in it
        // has the focus, whose own keys are its key table's (#148, #206).
        element.tabIndex = -1;
        const key = (kind) => (event) => {
          if (event.target.closest("textarea")) return;
          if (node.props["raw-keys"]) {
            event.preventDefault();
            this.post(keyEvent(node.id, event, null, kind));
          } else if (kind === "key-down" && Array.isArray(node.props.keys)
                     && node.props.keys.includes(keyName(event))) {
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
      case "menu":
        element = document.createElement("div");
        element.style.left = `${this.lastPointer.x}px`;
        element.style.top = `${this.lastPointer.y}px`;
        break;
      case "presentation":
        element = this.inPicture(node)
          ? document.createElementNS(SVG, "g")
          : document.createElement("span");
        break;
      case "block":
        element = document.createElement("div");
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
    return element;
  }

  editor(node) {
    const area = document.createElement("textarea");
    area.spellcheck = false;
    area.rows = 1;
    area.value = node.props.text ?? "";
    area.addEventListener("input", () => {
      node.props.text = area.value;
      this.fit(area);
      this.post(editEvent(node.id, area.value, area.selectionStart, area.selectionEnd));
    });
    area.addEventListener("keydown", (event) => {
      const keys = node.props.keys;
      // An Enter that confirms an input method's composition is the
      // browser's, as the rest of input methods are (decision 5).
      if (event.isComposing || event.keyCode === 229) return;
      if (Array.isArray(keys) && keys.includes(keyName(event))) {
        event.preventDefault();
        this.post(keyEvent(node.id, event, area));
      }
    });
    queueMicrotask(() => this.fit(area));
    return area;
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
      e.setAttribute("class", `q-drawing q-drawing-${scale ?? "fixed"}`);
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
      element.setAttribute("class", `q-${node.kind}`);
      return;
    }
    const classes = [`q-${node.kind}`];
    const style = node.props.style;
    if (Array.isArray(style)) {
      const [family, face, size] = style;
      if (family instanceof Sym) classes.push(`q-family-${family.name}`);
      if (face instanceof Sym) classes.push(`q-face-${face.name}`);
      if (size instanceof Sym) classes.push(`q-size-${size.name}`);
    }
    if (node.props.ink instanceof Sym) classes.push(`q-ink-${node.props.ink.name}`);
    if (node.props.layout instanceof Sym) classes.push(`q-layout-${node.props.layout.name}`);
    // A property the theme has a role for is drawn in that role's look.
    for (const role of this.model.theme.roles.keys()) {
      if (node.props[role]) classes.push(`q-role-${role.toLowerCase()}`);
    }
    if (node.kind === "editor") element.readOnly = !!node.props.readonly;
    if (node.kind === "editor") classes.push("q-editor");
    if (node.kind === "text" && node.props.title) classes.push("q-title");
    element.className = classes.join(" ");
    if (node.kind === "button") {
      element.textContent = node.props.label ?? "";
      element.disabled = !node.props.enabled;
    }
  }

  // A shape is filled with its ink, or, unfilled or a line, drawn in it.
  shapeStyle(node) {
    const element = node.dom;
    const p = node.props;
    const ink = p.ink instanceof Sym ? p.ink.name : "ink";
    const classes = [`q-${node.kind}`];
    if (node.kind === "shape") {
      const type = p.type?.name;
      const line = type === "line" || type === "polyline";
      classes.push(!line && p.filled ? `q-fill-${ink}` : `q-stroke-${ink}`);
      if (type === "text") classes.push("q-drawn-text");
      const style = p.style;
      if (Array.isArray(style)) {
        const [family, face, size] = style;
        if (family instanceof Sym) classes.push(`q-family-${family.name}`);
        if (face instanceof Sym) classes.push(`q-face-${face.name}`);
        if (size instanceof Sym) classes.push(`q-size-${size.name}`);
      }
    }
    element.setAttribute("class", classes.join(" "));
    this.geometry(node);
  }

  apply(text) {
    this.model.applyText(text);
    if (typeof requestAnimationFrame === "function") this.animate();
  }
}

const SVG = "http://www.w3.org/2000/svg";
const SHAPES = {
  rectangle: "rect", ellipse: "ellipse", line: "line", polyline: "polyline",
  polygon: "polygon", text: "text",
};
