// What an exported application's page keeps of its user's data (#344;
// lisp/library/kept-data.lisp has the other half).
//
// The world says which objects of its stores changed, each as a row of text
// this file does not look into, and the browser keeps the last row of each in
// IndexedDB, under the application's id. IndexedDB and not the file system
// that keeps the environment's worlds (worlds.js), because a page opened from
// a disk is refused that one, and because it writes several rows as one: a
// transaction in the program is a transaction here.

import { print, readAll } from "./sexp.js";

// ---- entries -----------------------------------------------------------------
//
// Between the machine and the page a list of texts is one text, each its
// length, a colon and itself. The machine counts characters, and JavaScript
// counts an emoji as two.

export function entriesText(entries) {
  return entries.map((entry) => `${Array.from(entry).length}:${entry}`).join("");
}

export function entriesOf(text) {
  const entries = [];
  const all = Array.from(text);
  for (let at = 0; at < all.length;) {
    const colon = all.indexOf(":", at);
    const end = colon + 1 + parseInt(all.slice(at, colon).join(""), 10);
    entries.push(all.slice(colon + 1, end).join(""));
    at = end;
  }
  return entries;
}

// ---- the database ------------------------------------------------------------

const asked = (request) => new Promise((resolve, reject) => {
  request.onsuccess = () => resolve(request.result);
  request.onerror = () => reject(request.error);
});
const ended = (transaction) => new Promise((resolve, reject) => {
  transaction.oncomplete = () => resolve();
  transaction.onabort = () => reject(transaction.error ?? new Error("the write was given up"));
});

// The browser's database for the application ID, taken over by this page. The
// page opened last is the one that keeps: it leaves a token of its own, and
// every write looks for it first, in the same transaction. A page that finds
// another's has been replaced, and its numbers for new objects may be the
// other's too, so it writes nothing more. This is a *fencing token*.
//
// A database that opens after its page has gone on without it takes nothing
// over: WANTED says whether the page still waits.
export async function openDatabase(id, wanted = () => true) {
  const opening = indexedDB.open(`quokka-application:${id}`, 1);
  opening.onupgradeneeded = () => {
    opening.result.createObjectStore("rows");
    opening.result.createObjectStore("writer");
  };
  const database = await asked(opening);
  if (!wanted()) {
    database.close();
    throw new Error("it opened too late");
  }
  const token = `${Date.now()}-${Math.random()}`;

  const taking = database.transaction(["rows", "writer"], "readwrite");
  taking.objectStore("writer").put(token, "token");
  const rows = taking.objectStore("rows");
  const [keys, texts] = await Promise.all([asked(rows.getAllKeys()), asked(rows.getAll())]);
  await ended(taking);

  return {
    rows: keys.map(([store, number], i) => [store, number, texts[i]]),
    // CHANGES, a list of [store, number, text], all or none; and whether this
    // page is still the one that keeps.
    async write(changes) {
      const writing = database.transaction(["rows", "writer"], "readwrite");
      const done = ended(writing);
      done.catch(() => {});
      if (await asked(writing.objectStore("writer").get("token")) !== token) return false;
      const rows = writing.objectStore("rows");
      for (const [store, number, text] of changes) rows.put(text, [store, number]);
      await done;
      return true;
    },
    async clear() {
      const clearing = database.transaction("rows", "readwrite");
      clearing.objectStore("rows").clear();
      await ended(clearing);
    },
  };
}

// The rows of the world running in this page, and their writes to DATABASE,
// one after another. A write that fails is said through ON_TROUBLE, with a
// sentence, and its rows wait for the next, which writes them too; when one
// succeeds, ON_TROUBLE is called with null.
export class Kept {
  #database;
  #onTrouble;
  #waiting = new Map();      // the last row of each object not yet written
  #writing = null;
  #troubled = false;
  replaced = false;          // another page keeps this application now

  constructor(database, onTrouble = () => {}) {
    this.#database = database;
    this.#onTrouble = onTrouble;
  }

  // What the machine is given before the world starts.
  static entries(database) {
    return entriesText(database ? ["yes", ...database.rows.map(print)] : ["no"]);
  }

  // TEXT is what the world wrote since the last call, an entry for each
  // transaction.
  add(text) {
    if (!text || this.replaced) return;
    for (const entry of entriesOf(text)) {
      for (const row of readAll(entry)[0]) this.#waiting.set(print(row.slice(0, 2)), row);
    }
    this.#writing ??= this.#write();
  }

  // Resolves when what was added so far has been tried.
  async written() { await this.#writing; }

  async #write() {
    // Whole transactions only: what is added meanwhile is the next write's.
    let failed = false;
    while (this.#waiting.size > 0 && !failed && !this.replaced) {
      const rows = [...this.#waiting];
      try {
        if (await this.#database.write(rows.map(([, row]) => row))) {
          for (const [key, row] of rows) {
            if (this.#waiting.get(key) === row) this.#waiting.delete(key);
          }
          if (this.#troubled) this.#onTrouble(null);
          this.#troubled = false;
        } else {
          this.replaced = true;
          this.#onTrouble("This application was opened in another tab or window since. What you do " +
                          "here is not saved any more. Reload this page to go on here.");
        }
      } catch (error) {
        console.error("the data could not be written", error);
        failed = this.#troubled = true;
        this.#onTrouble("What you enter is not being saved: " +
                        (error?.name === "QuotaExceededError" ? "the browser's storage is full."
                          : `${error?.message ?? error}.`));
      }
    }
    this.#writing = null;
  }
}
