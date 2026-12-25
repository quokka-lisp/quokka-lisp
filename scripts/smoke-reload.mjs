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

import { url, attach, evaluate, fail, finish, ready, send, shows, sleep, type, until } from "./browser.mjs";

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
