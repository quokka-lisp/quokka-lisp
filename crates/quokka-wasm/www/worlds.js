// The worlds the page keeps, in a directory of the browser's Origin Private
// File System (docs/design.md, *Saving and coming back*; #209).
//
//   <root>/<id>/meta.json          {name, current: "a" | "b", opened, size,
//                                    savePoints: [{id, name, time, size}]}
//   <root>/<id>/snapshot-a.qi, snapshot-b.qi   the current one and the last
//   <root>/<id>/savepoint-<id>.qi  each save point's image (#328)
//   <root>/<id>/definitions.journal, data.journal, listener.journal
//                                   entries since the current snapshot, each
//                                   its length, a colon and itself
//                                   (`%journal-entries`)
//
// Everything here takes the directory as an argument and touches nothing
// else of the page, so that it runs in Node against a directory kept in
// memory (`scripts/storage-test.mjs`, #226): this is the code that can lose
// a person's work, and a headless browser's virtual time does not wait for
// the file system, so nothing ran it until then.

// The journals a world keeps (`journals.lisp`): every listener form with the
// host's answers, and store transactions (#209, #219). The definitions
// journal is no longer written, and one a world still has is replayed.
export const JOURNALS = ["definitions", "data", "listener"];

export const readText = async (dir, name) => {
  try { return await (await (await dir.getFileHandle(name)).getFile()).text(); }
  catch { return null; }
};

export const readBytes = async (dir, name) =>
  new Uint8Array(await (await (await dir.getFileHandle(name)).getFile()).arrayBuffer());

// Write a file whole. A writable writes to a file of its own, which `close`
// moves into place, so a write is all or nothing.
export const write = async (dir, name, data) => {
  const handle = await dir.getFileHandle(name, { create: true });
  const writable = await handle.createWritable();
  await writable.write(data);
  await writable.close();
};

// TEXT after what the file holds. The browser still copies the file into the
// writable's own file (`keepExistingData`) and moves it back on `close`,
// which keeps the write all or nothing, but the page no longer joins, encodes
// and sends every entry of the session for each new one (#221).
export const append = async (dir, name, text) => {
  const handle = await dir.getFileHandle(name, { create: true });
  const size = (await handle.getFile()).size;
  const writable = await handle.createWritable({ keepExistingData: true });
  await writable.seek(size);
  await writable.write(text);
  await writable.close();
};

// Every world under ROOT, the one opened last first.
export async function listWorlds(root) {
  const worlds = [];
  if (!root) return worlds;
  for await (const [id, dir] of root.entries()) {
    if (dir.kind !== "directory") continue;
    let meta = null;
    try { meta = JSON.parse((await readText(dir, "meta.json")) ?? "null"); } catch {}
    if (meta) worlds.push({ id, dir, meta });
  }
  return worlds.sort((a, b) => (b.meta.opened ?? 0) - (a.meta.opened ?? 0));
}

// A new world under ROOT, from the bytes of an image. Its meta.json is
// written last: a world with none is not listed, so one left half made by a
// tab that died is never opened.
export async function createWorld(root, name, bytes, now = Date.now()) {
  const id = `w${now}`;
  const dir = await root.getDirectoryHandle(id, { create: true });
  await write(dir, "snapshot-a.qi", bytes);
  for (const kind of JOURNALS) await write(dir, `${kind}.journal`, "");
  const meta = { name, current: "a", opened: now, size: bytes.length };
  await write(dir, "meta.json", JSON.stringify(meta));
  return { id, dir, meta };
}

// What opening WORLD reads: its current snapshot, and each journal's text
// (a world kept before the listener journal has no file for it).
export async function readWorld(world) {
  await finishRestore(world);
  const bytes = await readBytes(world.dir, `snapshot-${world.meta.current}.qi`);
  const journals = {};
  for (const kind of JOURNALS) journals[kind] = (await readText(world.dir, `${kind}.journal`)) ?? "";
  return { bytes, journals };
}

// WORLD was opened now: it goes first on the start page, and a reload opens it.
export async function noteOpened(world, now = Date.now()) {
  world.meta = { ...world.meta, opened: now };
  await write(world.dir, "meta.json", JSON.stringify(world.meta));
}

// Open WORLD at its last checkpoint: what was done since is dropped (#223).
export async function dropJournals(world) {
  for (const kind of JOURNALS) await write(world.dir, `${kind}.journal`, "");
}

// ---- save points (#328) -----------------------------------------------------
//
// A save point is an image of the whole world kept under a name until the
// person forgets it; restoring one brings the world back as it was, data
// and all. Checkpoints never touch them, as the design asks: named save
// points are never pruned without being asked. The newest is first in
// meta.savePoints.

// Keep BYTES, the world as it is now, as a save point named NAME. The
// image is written before meta.json names it, so a tab that dies between
// the two leaves an image no list names, never a name with no image.
export async function addSavePoint(world, name, bytes, now = Date.now()) {
  const id = `s${now}`;
  await write(world.dir, `savepoint-${id}.qi`, bytes);
  const point = { id, name, time: now, size: bytes.length };
  world.meta = { ...world.meta, savePoints: [point, ...(world.meta.savePoints ?? [])] };
  await write(world.dir, "meta.json", JSON.stringify(world.meta));
  return point;
}

// Forget the save point ID: off the list first, then its image, so that a
// failure between the two leaves an image no list names.
export async function forgetSavePoint(world, id) {
  const points = world.meta.savePoints ?? [];
  if (!points.some((p) => p.id === id)) return;
  world.meta = { ...world.meta, savePoints: points.filter((p) => p.id !== id) };
  await write(world.dir, "meta.json", JSON.stringify(world.meta));
  try { await world.dir.removeEntry(`savepoint-${id}.qi`); } catch {}
}

// Make the save point ID the world's snapshot, with empty journals: opened
// next, the world is as it was then. It takes several writes, and a tab can
// die between any two: with the journals half emptied, the world would open
// with some of the entries written after its checkpoint and not others, and
// with the snapshot switched first, the save point's image would replay
// journals written after it. So meta.json says first that the world is being
// restored, which one write makes true or not, and the rest follows from
// that: `finishRestore` does it, now or, after a tab died, when the world is
// next opened. It is a database's redo record, and as there, every step after
// it can be done twice.
export async function restoreSavePoint(world, id) {
  if (!(world.meta.savePoints ?? []).some((p) => p.id === id)) {
    throw new Error("there is no such save point");
  }
  world.meta = { ...world.meta, restoring: id };
  await write(world.dir, "meta.json", JSON.stringify(world.meta));
  await finishRestore(world);
}

// Finish restoring the save point meta.json names, if it names one.
export async function finishRestore(world) {
  const id = world.meta.restoring;
  if (!id) return;
  let bytes;
  try {
    bytes = await readBytes(world.dir, `savepoint-${id}.qi`);
  } catch (error) {
    if (error?.name !== "NotFoundError") throw error;
    // The save point's image is gone, removed by hand or by the browser:
    // nothing has been done yet, so the world stays as it was, and is not
    // left refusing to open.
    const { restoring, ...meta } = world.meta;
    world.meta = meta;
    await write(world.dir, "meta.json", JSON.stringify(world.meta));
    return;
  }
  await dropJournals(world);
  const next = world.meta.current === "a" ? "b" : "a";
  await write(world.dir, `snapshot-${next}.qi`, bytes);
  const { restoring, ...meta } = world.meta;
  world.meta = { ...meta, current: next, size: bytes.length };
  await write(world.dir, "meta.json", JSON.stringify(world.meta));
}

export async function deleteWorld(root, world) {
  await root.removeEntry(world.id, { recursive: true });
}

// What went wrong with a write, in the person's words, by the errors the
// file system's specification names.
export function storageTrouble(error) {
  switch (error?.name) {
    case "QuotaExceededError": return "the browser's storage is full";
    case "NotFoundError": return "its files were removed, perhaps from another tab";
    case "NoModificationAllowedError": return "another tab is writing its files";
    default: return `it could not be written (${error?.message ?? error})`;
  }
}

// The journals of the world open in this tab: the entries written since its
// snapshot, kept here, and their writes to WORLD's files, one after another.
//
// Each entry is appended to its file as it comes, so a tab that dies a
// second later loses nothing. A write that fails (a full disk, the world
// deleted from another tab's start page) is said through ON_TROUBLE, and
// every write after it writes the files whole from the entries kept here,
// which are all of them since the snapshot. Only a whole write that
// succeeds says the files are whole again (ON_TROUBLE with null): an append
// that succeeds after one that failed adds its entry behind the gap (#222).
// WORLD null is a world kept nowhere, whose entries are kept here only.
export class Journals {
  #world;
  #onTrouble;
  #failed = false;
  #trouble = null;          // {since, error} while the files are not whole
  #queue = Promise.resolve();

  constructor(world, { initial = {}, onTrouble = () => {} } = {}) {
    this.#world = world;
    this.#onTrouble = onTrouble;
    this.entries = Object.fromEntries(
      JOURNALS.map((kind) => [kind, initial[kind] ? [initial[kind]] : []]));
  }

  // Resolves when every write queued so far has been tried. It never
  // rejects: a failure is caught, and said, where it happens.
  get written() { return this.#queue; }

  // Since when, and why, the files have not held every entry; or null.
  get trouble() { return this.#trouble; }

  // Keep ADDED, a list of [kind, text], and write it.
  add(added) {
    if (added.length === 0) return;
    for (const [kind, text] of added) this.entries[kind].push(text);
    if (!this.#world) return;
    if (this.#failed) {
      this.#writeWhole();
    } else {
      const dir = this.#world.dir;
      this.#enqueue(async () => {
        for (const [kind, text] of added) await append(dir, `${kind}.journal`, text);
      });
    }
  }

  // A checkpoint: BYTES, the world's image as it is now, holds every entry
  // kept here. Check it (VERIFY rejects for one that does not load), write
  // it beside the current snapshot, make it the current one, and only then
  // drop the entries it holds and write the journals without them. A
  // failure before the switch leaves the old snapshot and the whole
  // journals; after it, the world skips the entries it already holds when
  // it replays (#209). Rejects if the checkpoint failed.
  async checkpoint(bytes, verify) {
    const world = this.#world;
    const cut = Object.fromEntries(JOURNALS.map((kind) => [kind, this.entries[kind].length]));
    try {
      await verify(bytes);
      const next = world.meta.current === "a" ? "b" : "a";
      await this.#queue;
      await write(world.dir, `snapshot-${next}.qi`, bytes);
      world.meta = { ...world.meta, current: next, size: bytes.length };
      await write(world.dir, "meta.json", JSON.stringify(world.meta));
      for (const kind of JOURNALS) this.entries[kind] = this.entries[kind].slice(cut[kind]);
      this.#writeWhole();
      await this.#queue;
    } catch (error) {
      // The world's files are gone: what the journals held went with them,
      // so it is said now, not when the world next writes an entry.
      if (error?.name === "NotFoundError") this.#notKept(error);
      throw error;
    }
  }

  // The text of each journal is taken when the write is queued, not when it
  // runs, so a write queued after it adds only what came later.
  #writeWhole() {
    const dir = this.#world.dir;
    const texts = JOURNALS.map((kind) => [kind, this.entries[kind].join("")]);
    this.#enqueue(async () => {
      for (const [kind, text] of texts) await write(dir, `${kind}.journal`, text);
    }, true);
  }

  #enqueue(task, whole = false) {
    this.#queue = this.#queue.then(task).then(
      () => {
        if (whole) {
          this.#failed = false;
          if (this.#trouble) {
            this.#trouble = null;
            this.#onTrouble(null);
          }
        }
      },
      (error) => {
        console.error("a journal could not be written; the next write writes it whole", error);
        this.#notKept(error);
      });
  }

  #notKept(error) {
    this.#failed = true;
    this.#trouble = { since: this.#trouble?.since ?? new Date(), error };
    this.#onTrouble(this.#trouble);
  }
}
