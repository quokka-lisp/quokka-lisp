// A headless Chrome driven in real time over the DevTools protocol, through a
// pipe, for the smoke tests that virtual time cannot run (it does not wait
// for the browser's file system or its streams): smoke-reload.mjs and
// smoke-export.mjs.
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const [browser, url] = process.argv.slice(2);
const test = process.argv[1].split("/").pop().replace(/\.mjs$/, "");
if (!browser || !url) {
  console.error(`usage: node scripts/${test}.mjs BROWSER URL`);
  process.exit(2);
}
export { url };

export const profile = mkdtempSync(join(tmpdir(), `${test}-`));
const chrome = spawn(browser, [
  "--headless=new", "--no-sandbox", "--disable-gpu", "--no-first-run",
  "--remote-debugging-pipe", `--user-data-dir=${profile}`, "about:blank",
], { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });

// End the browser, and remove its profile once it has gone: it writes there
// until it exits.
export const finish = (code) => {
  chrome.once("exit", () => {
    rmSync(profile, { recursive: true, force: true, maxRetries: 5 });
    process.exit(code);
  });
  chrome.kill();
};
// Never settles, so that whatever awaits it goes no further while the
// browser is ended.
export const fail = (message) => {
  console.error(`${test}: ${message}`);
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

export function send(method, params = {}, sessionId) {
  const id = ++next;
  chrome.stdio[3].write(JSON.stringify({ id, method, params, sessionId }) + "\0");
  return new Promise((resolve, reject) => waiting.set(id, { resolve, reject }));
}

export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// ---- driving the page --------------------------------------------------------

// Attach to a page target, the first the browser has when none is named,
// and answer the session's id.
export async function attach(targetId) {
  for (let i = 0; !targetId && i < 50; i++) {
    const { targetInfos } = await send("Target.getTargets");
    targetId = targetInfos.find((t) => t.type === "page")?.targetId;
    if (!targetId) await sleep(100);
  }
  if (!targetId) await fail("the browser has no page");
  const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
  return sessionId;
}

export const evaluate = async (session, expression) => {
  const { result, exceptionDetails } = await send("Runtime.evaluate",
    { expression, awaitPromise: true, returnByValue: true }, session);
  if (exceptionDetails) throw new Error(exceptionDetails.text);
  return result.value;
};

// Wait until EXPRESSION is true in the page, or give up after SECONDS.
export async function until(session, expression, seconds, what) {
  for (let i = 0; i < seconds * 10; i++) {
    try { if (await evaluate(session, expression)) return; } catch {}
    await sleep(100);
  }
  const text = await evaluate(session, "document.body.innerText").catch(() => "");
  await fail(`${what} did not happen. The page says:\n${text.slice(0, 2000)}`);
}

// The listener's input has the focus when the environment is ready.

// Whether the page waits for a form: the listener has the focus.
export const ready = `(() => { const e = document.activeElement;
  return !!e && e.tagName === "TEXTAREA" && e.value === "" && !e.readOnly; })()`;

// Type FORM into the editor EDITOR, an expression, and press Enter.
export const type = (session, form, editor = "document.activeElement") => evaluate(session, `(() => {
  const editor = ${editor};
  editor.value = ${JSON.stringify(form)};
  editor.dispatchEvent(new Event("input"));
  editor.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", code: "Enter", bubbles: true }));
  return true; })()`);

export const shows = (text) => `document.body.innerText.includes(${JSON.stringify(text)})`;
