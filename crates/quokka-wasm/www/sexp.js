// S-expressions, as the display protocol carries them (docs/display.md,
// decision 1): lists, strings, integers, floats, keywords, nil and t. The
// world writes messages with `%wire-text` and reads events with
// `%read-event-text`, a small writer and reader of its own for just these
// kinds; this is the page's half of both.
//
// A list is a JavaScript array, a string a string, a number a number, nil
// null and t true. A keyword or other symbol is a `Sym`, whose name is kept
// in lower case: `:APPEND` is `new Sym("append")`, compared by `isSym`.

export class Sym {
  constructor(name) { this.name = name; }
  toString() { return ":" + this.name; }
}

export const isSym = (value, name) => value instanceof Sym && value.name === name;

// Every form in TEXT, in order.
export function readAll(text) {
  return [...readForms(text)];
}

// The forms in TEXT one at a time, each read only when it is asked for, so
// that a form that cannot be read throws after the ones before it have been
// used (#240).
export function* readForms(text) {
  let at = 0;

  const skip = () => {
    for (;;) {
      while (at < text.length && /\s/.test(text[at])) at++;
      if (text[at] === ";") {
        while (at < text.length && text[at] !== "\n") at++;
      } else {
        return;
      }
    }
  };

  const read = () => {
    skip();
    if (at >= text.length) throw new Error("end of input inside a form");
    const c = text[at];
    if (c === "(") {
      at++;
      const list = [];
      for (;;) {
        skip();
        if (text[at] === ")") { at++; return list; }
        if (at >= text.length) throw new Error("end of input inside a list");
        list.push(read());
      }
    }
    if (c === ")") throw new Error("unexpected )");
    if (c === '"') {
      at++;
      let out = "";
      while (at < text.length && text[at] !== '"') {
        if (text[at] === "\\") at++;
        out += text[at++];
      }
      at++;
      return out;
    }
    // A token, in which `|...|` keeps every character between the bars as
    // it is and `\` the one after it: how the world prints a symbol whose
    // name would otherwise read as something else. Such a symbol is never
    // a number, nil or t, and keeps its case.
    let token = "";
    let quoted = false;
    while (at < text.length && !/[\s()";]/.test(text[at])) {
      if (text[at] === "|") {
        quoted = true;
        at++;
        while (at < text.length && text[at] !== "|") {
          if (text[at] === "\\") at++;
          token += text[at++];
        }
        at++;
      } else if (text[at] === "\\") {
        quoted = true;
        at++;
        if (at < text.length) token += text[at++];
      } else {
        token += text[at++];
      }
    }
    return quoted ? new Sym(token.replace(/^:/, "")) : atom(token);
  };

  for (;;) {
    skip();
    if (at >= text.length) return;
    yield read();
  }
}

// A token: a number, nil, t, or a symbol. The world prints a double as
// `0.5` or `1.5e300`; an exponent marker of another float format (`d`, `f`,
// `s`, `l`) is read as `e` should one arrive.
function atom(token) {
  if (/^[+-]?\d+\.?$/.test(token)) return parseInt(token, 10);
  if (/^[+-]?(\d+\.?\d*|\.\d+)([eEdDfFsSlL][+-]?\d+)?$/.test(token)) {
    return parseFloat(token.replace(/[dDfFsSlL]/, "e"));
  }
  const upper = token.toUpperCase();
  if (upper === "NIL") return null;
  if (upper === "T") return true;
  return new Sym(token.replace(/^:/, "").toLowerCase());
}

// VALUE printed for the world's reader.
export function print(value) {
  if (value === null || value === undefined || value === false) return "nil";
  if (value === true) return "t";
  if (Array.isArray(value)) return "(" + value.map(print).join(" ") + ")";
  if (value instanceof Sym) return ":" + value.name;
  // A fraction as JavaScript writes it, `0.0167` or `1e-7`: the world's
  // event reader (`%read-event-text`) and the host's frame merging
  // (`frame_seconds`) read exactly that, as a double. This once wrote
  // `0.0167d0`, Common Lisp's way of saying "a double" to the full reader,
  // which neither of the two takes, and every event with a fraction was
  // dropped (#229). Infinity and NaN have no printed form the world reads:
  // they go as nil, which an event's field takes as absent.
  if (typeof value === "number") return Number.isFinite(value) ? String(value) : "nil";
  return '"' + String(value).replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"';
}

// A keyword, for building events: kw("edit").
export const kw = (name) => new Sym(name);
