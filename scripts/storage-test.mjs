// The page's storage (crates/quokka-wasm/www/worlds.js), run in Node against
// a directory kept in memory that stands in for the browser's Origin Private
// File System (#226). Nothing else runs this code: the browser smoke test's
// virtual time does not wait for the file system, so it opens every page with
// a form, kept nowhere. Run with `node scripts/storage-test.mjs`; it exits
// non-zero on the first failure.
//
// The stand-in has what worlds.js uses and no more: directories, files,
// writables that write to a copy and move it into place on `close` (which is
// what makes a browser's write all or nothing), and handles that stop
// working, with a NotFoundError, once their directory is removed. Every
// operation on it is counted, so that a test can make the Nth fail, or stop
// the "disk" at the Nth as a tab that dies does, and look at what is left.

import {
  JOURNALS, listWorlds, createWorld, readWorld, deleteWorld, dropJournals,
  storageTrouble, Journals, addSavePoint, forgetSavePoint, restoreSavePoint,
  write,
} from "../crates/quokka-wasm/www/worlds.js";

const encoder = new TextEncoder();
const decoder = new TextDecoder();

class Disk {
  constructor() {
    this.root = { kind: "directory", entries: new Map(), removed: false };
    this.ops = 0;
    this.failAt = null;     // the operation that throws FAILURE
    this.failure = null;
    this.crashAt = null;    // the operation at which the disk is copied and stops
    this.crashed = null;    // the copy, once it has
  }
  // Every operation calls this first.
  step(node) {
    this.ops += 1;
    if (this.crashed) throw new DOMException("the tab is gone", "AbortError");
    if (this.crashAt === this.ops) {
      this.crashed = copy(this.root);
      throw new DOMException("the tab is gone", "AbortError");
    }
    if (this.failAt === this.ops) throw this.failure;
    if (node && node.removed) throw new DOMException("removed", "NotFoundError");
  }
  handle() { return new DirectoryHandle(this, this.root); }
}

function copy(node) {
  if (node.kind === "file") return { kind: "file", data: node.data.slice() };
  const entries = new Map();
  for (const [name, child] of node.entries) entries.set(name, copy(child));
  return { kind: "directory", entries, removed: false };
}

function markRemoved(node) {
  node.removed = true;
  if (node.kind === "directory") for (const child of node.entries.values()) markRemoved(child);
}

class DirectoryHandle {
  kind = "directory";
  constructor(disk, node) { this.disk = disk; this.node = node; }
  async getDirectoryHandle(name, { create = false } = {}) {
    this.disk.step(this.node);
    let child = this.node.entries.get(name);
    if (!child) {
      if (!create) throw new DOMException(name, "NotFoundError");
      child = { kind: "directory", entries: new Map(), removed: false };
      this.node.entries.set(name, child);
    }
    if (child.kind !== "directory") throw new DOMException(name, "TypeMismatchError");
    return new DirectoryHandle(this.disk, child);
  }
  async getFileHandle(name, { create = false } = {}) {
    this.disk.step(this.node);
    let child = this.node.entries.get(name);
    if (!child) {
      if (!create) throw new DOMException(name, "NotFoundError");
      child = { kind: "file", data: new Uint8Array(0), removed: false };
      this.node.entries.set(name, child);
    }
    if (child.kind !== "file") throw new DOMException(name, "TypeMismatchError");
    return new FileHandle(this.disk, child);
  }
  async removeEntry(name, { recursive = false } = {}) {
    this.disk.step(this.node);
    const child = this.node.entries.get(name);
    if (!child) throw new DOMException(name, "NotFoundError");
    if (child.kind === "directory" && child.entries.size && !recursive) {
      throw new DOMException(name, "InvalidModificationError");
    }
    this.node.entries.delete(name);
    markRemoved(child);
  }
  async *entries() {
    this.disk.step(this.node);
    for (const [name, child] of [...this.node.entries]) {
      yield [name, child.kind === "directory"
        ? new DirectoryHandle(this.disk, child)
        : new FileHandle(this.disk, child)];
    }
  }
}

class FileHandle {
  kind = "file";
  constructor(disk, node) { this.disk = disk; this.node = node; }
  async getFile() {
    this.disk.step(this.node);
    const data = this.node.data.slice();
    return {
      size: data.length,
      text: async () => decoder.decode(data),
      arrayBuffer: async () => data.buffer,
    };
  }
  async createWritable({ keepExistingData = false } = {}) {
    this.disk.step(this.node);
    const disk = this.disk;
    const node = this.node;
    let data = keepExistingData ? node.data.slice() : new Uint8Array(0);
    let at = 0;
    return {
      async seek(position) { disk.step(node); at = position; },
      async write(chunk) {
        disk.step(node);
        const bytes = typeof chunk === "string" ? encoder.encode(chunk) : new Uint8Array(chunk);
        const next = new Uint8Array(Math.max(data.length, at + bytes.length));
        next.set(data);
        next.set(bytes, at);
        data = next;
        at += bytes.length;
      },
      // The write lands only here, whole.
      async close() { disk.step(node); node.data = data; },
    };
  }
}

// ---- worlds as the test makes them ------------------------------------------
//
// A test's "image" is the text `upto N`: the world as it was after entry N.
// An entry is written as the world writes one (`%write-journal`): its length,
// a colon, and its sequence number, a space and its payload.

const image = (n) => encoder.encode(`upto ${n}`);
const entry = (n) => {
  const text = `${n} form-${n}`;
  return `${text.length}:${text}`;
};

// What a world opened from DIRECTORY (a copied disk's node) would hold, as
// replay rebuilds it: the snapshot's entries, and every journal entry after
// them. Throws if the world could not be opened, or a journal is torn.
function recoverable(worldNode) {
  const file = (name) => {
    const node = worldNode.entries.get(name);
    return node ? decoder.decode(node.data) : null;
  };
  const meta = JSON.parse(file("meta.json"));
  const snapshot = file(`snapshot-${meta.current}.qi`);
  if (snapshot === null) throw new Error(`meta.json names snapshot-${meta.current}.qi, which is not there`);
  const upto = Number(/^upto (\d+)$/.exec(snapshot)[1]);
  const held = new Set();
  for (let n = 1; n <= upto; n++) held.add(n);
  for (const kind of JOURNALS) {
    const text = file(`${kind}.journal`) ?? "";
    for (let at = 0; at < text.length;) {
      const colon = text.indexOf(":", at);
      const length = Number(text.slice(at, colon));
      const body = text.slice(colon + 1, colon + 1 + length);
      if (colon < 0 || body.length !== length) throw new Error(`${kind}.journal is torn: ${JSON.stringify(text)}`);
      held.add(Number(body.split(" ")[0]));
      at = colon + 1 + length;
    }
  }
  return held;
}

function check(condition, message) {
  if (!condition) {
    process.stderr.write(`storage-test: ${message}\n`);
    process.exit(1);
  }
}

// worlds.js says each failure in the console, as the page should; here the
// failures are the test's own doing, hundreds of them.
console.error = () => {};

const verifyAll = async () => {};

// A session in a world: entries come, a checkpoint, more entries. PROMISED
// gets every entry once a write of it is known to have finished, which the
// page knows as the journals' writes done with no trouble said: what a crash
// after that must not lose.
async function session(disk, promised) {
  const root = await disk.handle().getDirectoryHandle("worlds", { create: true });
  const world = await createWorld(root, "World 1", image(0), 1000);
  const journals = new Journals(world, { onTrouble: () => {} });
  journals.add([["listener", entry(1)]]);
  journals.add([["data", entry(2)], ["listener", entry(3)]]);
  await journals.written;
  if (!journals.trouble) [1, 2, 3].forEach((n) => promised.add(n));
  journals.add([["listener", entry(4)]]);
  await journals.checkpoint(image(4), verifyAll);
  promised.add(4);
  journals.add([["listener", entry(5)]]);
  journals.add([["data", entry(6)]]);
  await journals.written;
  if (!journals.trouble) [5, 6].forEach((n) => promised.add(n));
  await journals.checkpoint(image(6), verifyAll);
  journals.add([["listener", entry(7)]]);
  await journals.written;
  if (!journals.trouble) promised.add(7);
  return journals;
}

// ---- a clean session --------------------------------------------------------
let total;
{
  const disk = new Disk();
  const promised = new Set();
  const journals = await session(disk, promised);
  total = disk.ops;
  check(journals.trouble === null, "a clean session reported trouble");
  const worlds = await listWorlds(await disk.handle().getDirectoryHandle("worlds"));
  check(worlds.length === 1 && worlds[0].meta.current === "a",
    `two checkpoints from a leave snapshot a current: ${JSON.stringify(worlds.map((w) => w.meta))}`);
  const { bytes, journals: texts } = await readWorld(worlds[0]);
  check(decoder.decode(bytes) === "upto 6", `the current snapshot is ${decoder.decode(bytes)}`);
  check(texts.listener === entry(7) && texts.data === "" && texts.definitions === "",
    `the journals hold only what the snapshot does not: ${JSON.stringify(texts)}`);
  console.log(`storage-test: a session of ${total} operations writes what it should`);
}

// ---- a tab that dies at any operation ---------------------------------------
// Whatever operation the tab dies at, the world on the disk opens, nothing in
// it is torn, and it holds every entry whose write had finished.
for (let n = 1; n <= total; n++) {
  const disk = new Disk();
  disk.crashAt = n;
  const promised = new Set();
  try { await session(disk, promised); } catch {}
  check(disk.crashed, `the disk did not stop at operation ${n}`);
  const worlds = disk.crashed.entries.get("worlds");
  const [worldNode] = worlds ? [...worlds.entries.values()] : [];
  // A world whose meta.json is missing or was not finished is not listed
  // (`listWorlds`): it was still being made.
  let listed = false;
  try { listed = !!JSON.parse(decoder.decode(worldNode?.entries.get("meta.json")?.data ?? new Uint8Array())); } catch {}
  if (!listed) {
    check(promised.size === 0, `at operation ${n} the world is not listed, yet entries were kept`);
    continue;
  }
  let held;
  try { held = recoverable(worldNode); } catch (error) {
    check(false, `a tab that died at operation ${n} left a world that does not open: ${error.message}`);
  }
  for (const kept of promised) {
    check(held.has(kept), `a tab that died at operation ${n} lost entry ${kept}, whose write had finished`);
  }
}
console.log(`storage-test: a tab that dies at any of the ${total} operations loses nothing it had written`);

// ---- a write that fails at any operation ------------------------------------
// The disk is full for one operation. The session goes on, and the page tries
// a checkpoint that failed again, as it does when the world is next idle;
// then one more entry and a checkpoint. Every entry is on the disk, and the
// trouble said was taken back by the whole write that repaired it.
// The operations that make the world, which the page does once.
const firstWrite = await (async () => {
  const disk = new Disk();
  await createWorld(await disk.handle().getDirectoryHandle("worlds", { create: true }), "W", image(0), 1000);
  return disk.ops;
})();
for (let n = firstWrite + 1; n <= total; n++) {
  const disk = new Disk();
  disk.failAt = n;
  disk.failure = new DOMException("full", "QuotaExceededError");
  const said = [];
  const root = await disk.handle().getDirectoryHandle("worlds", { create: true });
  const world = await createWorld(root, "World 1", image(0), 1000);
  const journals = new Journals(world, { onTrouble: (t) => said.push(t) });
  const checkpoint = async (bytes) => {
    try { await journals.checkpoint(bytes, verifyAll); } catch {
      await journals.checkpoint(bytes, verifyAll);
    }
  };
  journals.add([["listener", entry(1)]]);
  journals.add([["data", entry(2)], ["listener", entry(3)]]);
  await journals.written;
  journals.add([["listener", entry(4)]]);
  await checkpoint(image(4));
  journals.add([["listener", entry(5)]]);
  journals.add([["data", entry(6)]]);
  await journals.written;
  await checkpoint(image(6));
  journals.add([["listener", entry(7)]]);
  await journals.written;
  journals.add([["listener", entry(8)]]);
  await journals.written;
  await checkpoint(image(8));
  const held = recoverable(copy(world.dir.node));
  for (let e = 1; e <= 8; e++) check(held.has(e), `a write that failed at operation ${n} lost entry ${e}`);
  check(journals.trouble === null, `after a failure at operation ${n} the trouble stayed: ${journals.trouble?.error}`);
  if (said.length) {
    check(said[0]?.error?.name === "QuotaExceededError" && said.at(-1) === null,
      `a failure at operation ${n} was said as ${JSON.stringify(said)}`);
    check(storageTrouble(said[0].error) === "the browser's storage is full", "the trouble's words");
  }
}
console.log("storage-test: a write that fails at any operation is said, repaired and unsaid");

// ---- two tabs ---------------------------------------------------------------
// One tab has a world open; another deletes it from its start page. The first
// says at its next entry that the world is not kept, and why; its checkpoint
// fails, and says so too.
{
  const disk = new Disk();
  const root = await disk.handle().getDirectoryHandle("worlds", { create: true });
  const world = await createWorld(root, "World 1", image(0), 1000);
  const said = [];
  const journals = new Journals(world, { onTrouble: (t) => said.push(t) });
  journals.add([["listener", entry(1)]]);
  await journals.written;
  const [other] = await listWorlds(await disk.handle().getDirectoryHandle("worlds"));
  await deleteWorld(await disk.handle().getDirectoryHandle("worlds"), other);
  journals.add([["listener", entry(2)]]);
  await journals.written;
  check(said.length === 1 && said[0].error.name === "NotFoundError",
    `a deleted world's next entry said ${JSON.stringify(said)}`);
  check(storageTrouble(said[0].error) === "its files were removed, perhaps from another tab",
    "the deleted world's words");
  let failed = false;
  try { await journals.checkpoint(image(2), verifyAll); } catch (error) { failed = error.name === "NotFoundError"; }
  check(failed, "a deleted world's checkpoint did not fail with NotFoundError");
  check(journals.trouble?.since === said[0].since, "the trouble keeps the time it began");
  check((await listWorlds(root)).length === 0, "the deleted world is still listed");
}
{
  // Opening a world at its last checkpoint drops what came after it.
  const disk = new Disk();
  const root = await disk.handle().getDirectoryHandle("worlds", { create: true });
  const world = await createWorld(root, "World 1", image(0), 1000);
  const journals = new Journals(world);
  journals.add([["listener", entry(1)]]);
  await journals.written;
  await dropJournals(world);
  const { journals: texts } = await readWorld(world);
  check(Object.values(texts).every((t) => t === ""), "dropJournals left entries");
}
console.log("storage-test: a world deleted from another tab says so in this one");

// ---- save points (#328) -----------------------------------------------------
// A world at its checkpoint `upto 4`, with entries 5 and 6 in its journals,
// and a save point taken at `upto 2`.
async function savedWorld(disk) {
  const root = await disk.handle().getDirectoryHandle("worlds", { create: true });
  const world = await createWorld(root, "World 1", image(4), 1000);
  const journals = new Journals(world);
  journals.add([["listener", entry(5)], ["data", entry(6)]]);
  await journals.written;
  await addSavePoint(world, "two", image(2), 2000);
  return world;
}
{
  const disk = new Disk();
  const world = await savedWorld(disk);
  await addSavePoint(world, "three", image(3), 3000);
  check(world.meta.savePoints.map((p) => p.name).join() === "three,two",
    `the save points are ${JSON.stringify(world.meta.savePoints)}, the newest not first`);
  const [listed] = await listWorlds(await disk.handle().getDirectoryHandle("worlds"));
  check(listed.meta.savePoints.length === 2, "meta.json does not list both save points");
  await forgetSavePoint(world, "s3000");
  check(world.meta.savePoints.length === 1 && !world.dir.node.entries.has("savepoint-s3000.qi"),
    "a forgotten save point is still kept");
  await restoreSavePoint(world, "s2000");
  const { bytes, journals: texts } = await readWorld(world);
  check(decoder.decode(bytes) === "upto 2", `the restored world is ${decoder.decode(bytes)}`);
  check(Object.values(texts).every((t) => t === ""), "a restored world kept the journals of the one it replaced");
  check(world.meta.savePoints.length === 1, "restoring a save point forgot it");
}
console.log("storage-test: save points are kept, forgotten and restored");

// Whatever operation the tab dies at while a save point is restored, the
// world opens as it was or as the save point has it: never with some of the
// entries after its checkpoint and not others, nor the save point's image
// with the journals written after it, either of which would be a world that
// never was.
{
  const disk = new Disk();
  const world = await savedWorld(disk);
  const before = disk.ops;
  await restoreSavePoint(world, "s2000");
  const restoring = disk.ops - before;
  const allowed = ["1,2,3,4,5,6", "1,2"];
  for (let n = 1; n <= restoring; n++) {
    const disk = new Disk();
    const world = await savedWorld(disk);
    disk.crashAt = disk.ops + n;
    try { await restoreSavePoint(world, "s2000"); } catch {}
    check(disk.crashed, `the disk did not stop at operation ${n} of the restore`);
    // The world is opened again from what the disk holds, which finishes
    // a restore that was begun.
    const after = new Disk();
    after.root = disk.crashed;
    const [reopened] = await listWorlds(await after.handle().getDirectoryHandle("worlds"));
    await readWorld(reopened);
    const worldNode = [...after.root.entries.get("worlds").entries.values()][0];
    let held;
    try { held = [...recoverable(worldNode)].sort((a, b) => a - b).join(); } catch (error) {
      check(false, `a tab that died at operation ${n} of a restore left a world that does not open: ${error.message}`);
    }
    check(allowed.includes(held), `a tab that died at operation ${n} of a restore left a world holding ${held}`);
  }
  console.log(`storage-test: a tab that dies at any of a restore's ${restoring} operations leaves a world that was`);
}

// A restore begun for a save point whose image has since gone (removed by
// hand, or by the browser) does nothing: the world opens as it was, and
// does not refuse to open for ever.
{
  const disk = new Disk();
  const world = await savedWorld(disk);
  world.meta = { ...world.meta, restoring: "s2000" };
  await write(world.dir, "meta.json", JSON.stringify(world.meta));
  await world.dir.removeEntry("savepoint-s2000.qi");
  const { bytes, journals: texts } = await readWorld(world);
  check(decoder.decode(bytes) === "upto 4", `a restore with no image opened ${decoder.decode(bytes)}`);
  check(texts.listener !== "" && texts.data !== "", "a restore with no image dropped the journals");
  check(!("restoring" in world.meta), "a restore with no image is still recorded");
  console.log("storage-test: a restore whose save point has gone leaves the world as it was");
}
