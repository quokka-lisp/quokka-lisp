// Delimiters in a Lisp editor (#202, phase 5 step H).
//
// A parenthesis with no partner yet is marked, and so are the two at the
// caret. The page works this out itself, after every change and every move
// of the caret, because asking the world would put a round trip behind each
// arrow key. The rules are not the page's: the editor announces its syntax,
// worked out by the world from its readtable (`editor-syntax` in
// lisp/library/ui-editing.lisp), and this scanner follows it. It reads only
// as much Lisp as delimiters need: strings, comments, block comments, the
// escapes and characters (`#\(`), inside which a parenthesis is no
// delimiter. scripts/smoke-wasm.mjs holds it to the world's reader.
//
// Places are the units of the JavaScript string, as a textarea counts them.

// The syntax property as the world sent it, `{pairs: "()", quotes: "\"",
// ...}`, made ready to look characters up in.
export function prepare(syntax) {
  const s = syntax || {};
  const text = (v) => (typeof v === "string" ? v : "");
  const pairs = text(s.pairs);
  const closing = new Map();
  for (let i = 0; i + 1 < pairs.length; i += 2) closing.set(pairs[i], pairs[i + 1]);
  const block = Array.isArray(s.block) && typeof s.block[0] === "string" && typeof s.block[1] === "string"
    ? s.block : null;
  return {
    closing,
    closes: new Set(closing.values()),
    quotes: new Set(text(s.quotes)),
    escapes: new Set(text(s.escapes)),
    bars: new Set(text(s.bars)),
    comments: new Set(text(s.comments)),
    block,
    character: text(s.character) || null,
    terminators: new Set(text(s.terminators)),
  };
}

// Scan TEXT: each delimiter's partner, the places of those with none, and
// whether the text ends inside a form (an open list, string, bar or block
// comment), which is when the listener's Enter starts a new line rather
// than running it.
export function scan(text, syntax) {
  const partner = new Map();
  const unmatched = [];
  const stack = [];
  let open = false;
  const n = text.length;
  let i = 0;
  while (i < n) {
    const c = text[i];
    if (syntax.character && text.startsWith(syntax.character, i)) {
      // `#\(`: the character after the prefix is the character's.
      if (i + syntax.character.length >= n) open = true;
      i += syntax.character.length + 1;
    } else if (syntax.block && text.startsWith(syntax.block[0], i)) {
      // Block comments nest.
      let depth = 1;
      let j = i + syntax.block[0].length;
      while (j < n && depth > 0) {
        if (text.startsWith(syntax.block[1], j)) { depth -= 1; j += syntax.block[1].length; }
        else if (text.startsWith(syntax.block[0], j)) { depth += 1; j += syntax.block[0].length; }
        else j += 1;
      }
      if (depth > 0) open = true;
      i = j;
    } else if (syntax.escapes.has(c)) {
      if (i + 1 >= n) open = true;
      i += 2;
    } else if (syntax.bars.has(c)) {
      let j = i + 1;
      while (j < n && !syntax.bars.has(text[j])) j += syntax.escapes.has(text[j]) ? 2 : 1;
      if (j >= n) { open = true; i = n; } else i = j + 1;
    } else if (syntax.comments.has(c)) {
      const end = text.indexOf("\n", i);
      i = end < 0 ? n : end;
    } else if (syntax.quotes.has(c)) {
      let j = i + 1;
      while (j < n && text[j] !== c) j += syntax.escapes.has(text[j]) ? 2 : 1;
      if (j >= n) {
        unmatched.push(i);
        open = true;
        i = n;
      } else {
        partner.set(i, j);
        partner.set(j, i);
        i = j + 1;
      }
    } else if (syntax.closing.has(c)) {
      stack.push(i);
      i += 1;
    } else if (syntax.closes.has(c)) {
      const top = stack[stack.length - 1];
      if (top !== undefined && syntax.closing.get(text[top]) === c) {
        stack.pop();
        partner.set(top, i);
        partner.set(i, top);
      } else {
        unmatched.push(i);
      }
      i += 1;
    } else {
      i += 1;
    }
  }
  if (stack.length > 0) open = true;
  for (const at of stack) unmatched.push(at);
  unmatched.sort((a, b) => a - b);
  return { partner, unmatched, open };
}

// What to mark in TEXT with the caret at CARET (null with a selection or
// no focus): the unmatched delimiters, and the pair at the caret. "At the
// caret" is just after a closing delimiter or just before an opening one,
// as in Emacs's show-paren-mode; where both hold, the closing one wins.
export function marks(text, syntax, caret) {
  const { partner, unmatched } = scan(text, syntax);
  let matched = [];
  if (typeof caret === "number") {
    const before = caret - 1;
    const isClosing = (at) => syntax.closes.has(text[at]) || (syntax.quotes.has(text[at]) && partner.get(at) < at);
    const isOpening = (at) => syntax.closing.has(text[at]) || (syntax.quotes.has(text[at]) && partner.get(at) > at);
    if (before >= 0 && partner.has(before) && isClosing(before)) {
      matched = [partner.get(before), before];
    } else if (partner.has(caret) && isOpening(caret)) {
      matched = [caret, partner.get(caret)];
    }
  }
  return { unmatched, matched };
}

// The name around AT: the run of characters that are not whitespace and
// not terminating macro characters, which is where a token ends. Used to
// underline the name a Cmd-click would open; the world finds the name
// again itself, by the reader's own rules, when the click comes.
export function nameAround(text, syntax, at) {
  const inName = (c) => c !== undefined && !/\s/.test(c) && !syntax.terminators.has(c);
  if (!inName(text[at])) return null;
  let start = at;
  let end = at;
  while (start > 0 && inName(text[start - 1])) start -= 1;
  while (end < text.length && inName(text[end])) end += 1;
  return [start, end];
}
