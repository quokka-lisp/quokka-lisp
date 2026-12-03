// A world kept in a real browser survives its tab dying (#226): Chrome with
// no window and no virtual time, driven over the DevTools protocol, opens the
// environment with storage, types a form, waits for the checkpoint, types
// another and, as soon as that is in the journal, crashes the tab, which
// gives the page no `pagehide` and so no last checkpoint. A new tab opens the
// world again, the first form from the snapshot and the second from the
// journal, and is asked for both.
//
// `scripts/smoke-browser.sh` runs this with the browser it found and the port
// it serves the page on:
//
//   node scripts/smoke-reload.mjs BROWSER http://localhost:PORT/
//
// The protocol goes over a pipe (`--remote-debugging-pipe`: the browser reads
// commands on descriptor 3 and writes answers on 4, each a JSON text ended by
// a NUL), so this needs nothing but Node: no WebSocket and no library.

import { spawn } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const [browser, url] = process.argv.slice(2);
if (!browser || !url) {
  console.error("usage: node scripts/smoke-reload.mjs BROWSER URL");
  process.exit(2);
}

// A profile of its own, so that the page starts with no worlds.
const profile = mkdtempSync(join(tmpdir(), "quokka-reload-"));
const chrome = spawn(browser, [
  "--headless=new", "--no-sandbox", "--disable-gpu", "--no-first-run",
  "--remote-debugging-pipe", `--user-data-dir=${profile}`, "about:blank",
], { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });

// End the browser, and remove its profile once it has gone: it writes there
// until it exits.
const finish = (code) => {
  chrome.once("exit", () => {
    rmSync(profile, { recursive: true, force: true, maxRetries: 5 });
    process.exit(code);
  });
  chrome.kill();
};
// Never settles, so that whatever awaits it goes no further while the
// browser is ended.
const fail = (message) => {
  console.error(`smoke-reload: ${message}`);
  finish(1);
  return new Promise(() => {});
};
setTimeout(() => fail("no answer within 90 seconds"), 90_000).unref();
chrome.on("error", (error) => fail(`the browser did not start: ${error.message}`));

// ---- the protocol -----------------------------------------------------------

let next = 0;
const waiting = new Map();
let pending = "";
chrome.stdio[4].on("data", (chunk) => {
  pending += chunk.toString("utf8");
  let end;
  while ((end = pending.indexOf("\0")) >= 0) {
    const message = JSON.parse(pending.slice(0, end));
    pending = pending.slice(end + 1);
    const answer = waiting.get(message.id);
    if (!answer) continue;
    waiting.delete(message.id);
    if (message.error) answer.reject(new Error(`${message.error.message}`));
    else answer.resolve(message.result);
  }
});

function send(method, params = {}, sessionId) {
  const id = ++next;
  chrome.stdio[3].write(JSON.stringify({ id, method, params, sessionId }) + "\0");
  return new Promise((resolve, reject) => waiting.set(id, { resolve, reject }));
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// ---- driving the page --------------------------------------------------------

// Attach to a page target, the first the browser has when none is named,
// and answer the session's id.
async function attach(targetId) {
  for (let i = 0; !targetId && i < 50; i++) {
    const { targetInfos } = await send("Target.getTargets");
    targetId = targetInfos.find((t) => t.type === "page")?.targetId;
    if (!targetId) await sleep(100);
  }
  if (!targetId) await fail("the browser has no page");
  const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
  return sessionId;
}

const evaluate = async (session, expression) => {
  const { result, exceptionDetails } = await send("Runtime.evaluate",
    { expression, awaitPromise: true, returnByValue: true }, session);
  if (exceptionDetails) throw new Error(exceptionDetails.text);
  return result.value;
};

// Wait until EXPRESSION is true in the page, or give up after SECONDS.
async function until(session, expression, seconds, what) {
  for (let i = 0; i < seconds * 10; i++) {
    try { if (await evaluate(session, expression)) return; } catch {}
    await sleep(100);
  }
  const text = await evaluate(session, "document.body.innerText").catch(() => "");
  await fail(`${what} did not happen. The page says:\n${text.slice(0, 2000)}`);
}

// The listener's input has the focus when the environment is ready.
const ready = `(() => { const e = document.activeElement;
  return !!e && e.tagName === "TEXTAREA" && e.value === "" && !e.readOnly; })()`;

// Type FORM at the listener as a person would: the text, then Enter.
const type = (session, form) => evaluate(session, `(() => {
  const editor = document.activeElement;
  editor.value = ${JSON.stringify(form)};
  editor.dispatchEvent(new Event("input"));
  editor.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", code: "Enter", bubbles: true }));
  return true; })()`);

const shows = (text) => `document.body.innerText.includes(${JSON.stringify(text)})`;

// Does the stored world's listener journal hold TEXT? The profile is new, so
// the world is the only one.
const journalHolds = (text) => `(async () => {
  const worlds = await (await navigator.storage.getDirectory()).getDirectoryHandle("worlds");
  for await (const [, dir] of worlds.entries()) {
    const file = await (await dir.getFileHandle("listener.journal")).getFile();
    return (await file.text()).includes(${JSON.stringify(text)});
  }
  return false; })()`;

const first = await attach();
await send("Page.enable", {}, first);
await send("Page.navigate", { url }, first);
await until(first, ready, 30, "the environment opening a new world");

await type(first, "(defvar *from-the-snapshot* 4242)");
await until(first, shows("*FROM-THE-SNAPSHOT*"), 15, "the first form's answer");
await until(first, ready, 15, "a new prompt after the first form");
// The page checkpoints a second and a half after the world goes idle, and
// then the journal no longer holds the form: the snapshot does.
await until(first, journalHolds("*from-the-snapshot*"), 5, "the first form's journal entry");
await until(first, `(async () => !(await ${journalHolds("*from-the-snapshot*")}))()`, 15,
  "the checkpoint after the first form");

await type(first, "(defvar *from-the-journal* 17)");
await until(first, shows("*FROM-THE-JOURNAL*"), 15, "the second form's answer");
await until(first, journalHolds("*from-the-journal*"), 5, "the second form's journal entry");

// The tab dies as soon as the entry is appended, before the next checkpoint.
// Its answer may never come: the page is gone.
send("Page.crash", {}, first).catch(() => {});
await sleep(1000);
const gone = await Promise.race([
  evaluate(first, "1").then(() => false, () => true),
  sleep(3000).then(() => true),
]);
if (!gone) await fail("the tab was told to crash and still answers");

const { targetId } = await send("Target.createTarget", { url });
const second = await attach(targetId);
await until(second, ready, 30, "the world opening again in a new tab");
await type(second, "(list *from-the-snapshot* *from-the-journal*)");
await until(second, shows("(4242 17)"), 15, "both values in the new tab");

console.log("smoke-reload: a world kept a form through its snapshot and one through its journal when its tab died");
finish(0);
