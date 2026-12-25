// *Export As Web Page* in a real browser (#329): a small program is typed
// into the environment and exported, the browser saves the file, and the
// file is opened from the disk, where there is no server to help it. Then
// pages scripts/export-page-test.mjs made: one with the environment, one
// whose program fails. Run by scripts/smoke-browser.sh.
import { mkdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { url, attach, evaluate, finish, fail, profile, ready, send, shows, sleep, type, until } from "./browser.mjs";

const downloads = join(profile, "downloads");
mkdirSync(downloads);
const page = await attach();
await send("Page.enable", {}, page);
await send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: downloads });
await send("Page.navigate", { url }, page);
await until(page, ready, 30, "the environment opening a new world");

for (const [form, answer] of [
  ["(defpackage :tally (:use :common-lisp :quokka-ui))", '#<PACKAGE "TALLY">'],
  ["(in-package :tally)", "TALLY>"],
  ['(define-viewer tally-viewer () ((n :initform 0 :accessor n)) (:title "Tally"))', "TALLY-VIEWER"],
  ['(defmethod display-viewer ((v tally-viewer) stream) (format stream "counted ~D" (n v)))', "DISPLAY-VIEWER"],
  ["(define-command (count-one :applies-to tally-viewer :keys (:arrow-up) :bar t) (v) (incf (n v)))", "COUNT-ONE"],
  ["(define-system :tally (:packages :tally) (:main-view tally-viewer))", "#<SYSTEM tally>"],
]) {
  await type(page, form);
  await until(page, shows(answer), 15, form);
  await until(page, ready, 15, `a prompt after ${form}`);
}
const commandLine = `[...document.querySelectorAll("textarea")].at(-1)`;
await type(page, "Export As Web Page tally", commandLine);
await until(page, shows("tally.html is saved."), 60, "the export");

const file = join(downloads, "tally.html");
for (let i = 0; ; i++) {
  try { if (statSync(file).size > 0) break; } catch {}
  if (i > 100) await fail("the browser did not save tally.html");
  await sleep(100);
}
const open = (path) => send("Page.navigate", { url: pathToFileURL(path).href }, page);
await open(file);
await until(page, shows("counted 0"), 30, "the saved page showing the program");
const press = (key) => send("Input.dispatchKeyEvent", { type: "keyDown", key, code: key }, page);
await press("ArrowUp");
await until(page, shows("counted 1"), 10, "a key reaching the program");
if (await evaluate(page, `/Close|Split|Zoom|Desktop|Command:/.test(document.body.innerText)`)) {
  await fail("the saved page shows something of the environment");
}

await open("target/pages/hanoi-open.html");
await until(page, shows("Tower of Hanoi"), 30, "the page with the environment");
await until(page, shows("Desktop 1"), 5, "its desktops");
await open("target/pages/unstarted.html");
await until(page, shows("It could not start."), 30, "a program that cannot start saying so");
await until(page, shows("no good"), 1, "its error");
await open("target/pages/failing.html");
await until(page, shows("a small one"), 30, "the program that will fail");
await press("f");
await until(page, shows("no such card: 2"), 10, "the error on a page of its own");
await evaluate(page, `document.querySelector(".restart").click()`);
await until(page, shows("a small one"), 30, "the program started again");

console.log("smoke-export: a system became one HTML file, which ran from the disk");
finish(0);
