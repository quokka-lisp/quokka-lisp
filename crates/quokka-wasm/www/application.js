// The page of an exported application (#329): `export-page.js` puts this in
// one HTML file with the scripts it needs, the machine and the application's
// world. The file is complete, so it runs from a disk, without a web server.

import { Kept, openDatabase } from "./kept.js";
import { Runner } from "./runner.js";
import { print, kw } from "./sexp.js";
import init, { Quokka } from "./pkg/quokka_wasm.js";

// The bytes of a part of the file, which holds them compressed and in base
// 64, since HTML is text.
async function embedded(id) {
  const text = atob(document.getElementById(id).textContent.trim());
  const packed = Uint8Array.from(text, (c) => c.charCodeAt(0));
  const stream = new Blob([packed]).stream().pipeThrough(new DecompressionStream("gzip"));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

function save(name, contents, type) {
  const url = URL.createObjectURL(new Blob([contents], { type }));
  Object.assign(document.createElement("a"), { href: url, download: name }).click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

// The address of the page when it is opened without the data it keeps, which
// it then neither reads nor writes: the way out when a program fails on it.
const WITHOUT = "#without-saved-data";
const reopen = (hash) => {
  history.replaceState(null, "", location.pathname + location.search + hash);
  location.reload();
};

// A line above the application, until the person puts it away: TEXT, and
// ACTIONS, each [label, function]. One for each KIND; no text removes it.
function notice(kind, text, actions = []) {
  document.querySelector(`.notice[data-kind="${kind}"]`)?.remove();
  const surface = document.getElementById("surface");
  if (!text || !surface) return;
  const line = document.createElement("div");
  line.className = "notice";
  line.dataset.kind = kind;
  line.setAttribute("role", "status");
  line.append(Object.assign(document.createElement("span"), { className: "text", textContent: text }));
  for (const [label, act] of [...actions, ["Close", () => line.remove()]]) {
    line.append(Object.assign(document.createElement("button"),
                              { type: "button", textContent: label, onclick: act }));
  }
  surface.before(line);
}

// What the world says of the data (`%tell-of-kept`).
function sayOfKept(what, count) {
  if (what === "nothing") {
    notice("kept", "This browser keeps no data for this page, so what you enter here is gone when you close it.");
  } else if (what === "not-all") {
    notice("not-all", "Some of what you enter here is not kept when you close this page.");
  } else if (what === "unread") {
    notice("unread", `This version cannot show ${count === 1 ? "one thing" : `${count} things`} saved by ` +
                     "another version. Nothing was deleted.");
  }
}

// The database this page keeps its data in, or null. A browser may refuse
// one, or never answer.
async function databaseFor(id) {
  let waiting = true;
  try {
    return await Promise.race([
      openDatabase(id, () => waiting),
      new Promise((_, reject) => setTimeout(() => {
        waiting = false;
        reject(new Error("no answer"));
      }, 5000)),
    ]);
  } catch (error) {
    console.warn("this page keeps no data", error);
    return null;
  }
}

// A plain page over the application, which has no debugger to show: what
// went wrong, and what the person can do. Reloading starts the world the
// file holds, as it was exported, with the data KEPT, if there is any.
function showStopped(message, report, kept, hasData) {
  const page = document.createElement("div");
  page.className = "stopped";
  page.setAttribute("role", "alertdialog");
  page.innerHTML = `<h1></h1><p class="message"></p>
    <button type="button" class="restart">Restart</button>
    <button type="button" class="report">Save a report</button>
    <button type="button" class="without" hidden>Open without the saved data</button>
    <p class="note">The report is a text file with the error and the names of the
      functions that were running, for whoever made this application. Nothing is sent
      anywhere.</p>`;
  page.querySelector("h1").textContent = `${document.title} stopped`;
  page.querySelector(".message").textContent = message;
  const after = (act) => async () => { await kept?.written(); act(); };
  page.querySelector(".restart").onclick = after(() => location.reload());
  page.querySelector(".without").hidden = !hasData;
  page.querySelector(".without").onclick = after(() => reopen(WITHOUT));
  page.querySelector(".report").onclick = () =>
    save("report.txt", report, "text/plain;charset=utf-8");
  document.body.replaceChildren(page);
  page.querySelector(".restart").focus();
}

export async function runApplication() {
  const surface = document.getElementById("surface");
  // Only an open page, one with the environment, has a bar.
  const bar = document.getElementById("bar");
  const id = document.querySelector('meta[name="application-id"]').content;
  const without = location.hash === WITHOUT;
  let runner;
  let kept = null;
  let hasData = false;
  let written = "";
  const stopWith = (message, report) => {
    runner.stopped = true;
    showStopped(message, report, kept, hasData);
  };
  try {
    const [machine, world, database] = await Promise.all([
      embedded("machine"), embedded("world"), without ? null : databaseFor(id)]);
    if (database) {
      kept = new Kept(database, (trouble) => notice("trouble", trouble));
      hasData = database.rows.length > 0;
    }
    await init({ module_or_path: machine });
    const vm = new Quokka(world);
    vm.set_journal("kept", Kept.entries(database));
    runner = new Runner(vm, surface, {
      host(what, args) {
        if (what === "kept" && args[0]?.name === "interrupted") {
          stopWith("It did not finish reading what is saved here. Nothing was deleted.", written);
        } else if (what === "kept" && !without) {
          sayOfKept(args[0]?.name, args[1]);
        }
        if (what === "application-stopped") stopWith(String(args[0]), String(args[1]));
        if (what === "export-page") {
          runner.view.post(print([kw("page-exported"), kw("file"), args[0], kw("problem"),
            "this page does not hold what a new one is made of. Export System gives the files, " +
            "which Quokka can load."]));
        }
      },
      sliced(output) {
        if (output) console.log(output);
        written = (written + output).slice(-20000);
        const changes = runner.vm.take_journal("kept");
        if (changes) {
          hasData = true;
          kept?.add(changes);
        }
        // An open page's world writes the environment's journals as well.
        // They are kept nowhere, since its code is not, and the machine
        // would hold every entry until they are taken.
        for (const kind of ["definitions", "data", "listener"]) runner.vm.take_journal(kind);
      },
      idle() {
        // The command loop never ends unless it failed as it started.
        if (!runner.vm.busy()) stopWith(`It could not start.\n${written.trim().split("\n")[0]}`, written);
      },
      failed(error) {
        stopWith("Quokka's machine failed, which is a bug in Quokka and not in the application.",
                 `${error}\n${error.stack ?? ""}\n${written}`);
      },
    });
    if (bar) {
      bar.querySelector(".stop").onclick = () => runner.interrupt();
      bar.querySelector(".save").onclick = () =>
        save(`${document.title}.qi`, runner.vm.save(), "application/octet-stream");
      document.addEventListener("keydown", (event) => {
        if ((event.metaKey || event.ctrlKey) && event.key === ".") {
          event.preventDefault();
          runner.interrupt();
        }
      });
    }
    if (without) {
      notice("without", "Opened without the saved data. What you do here is not saved.", [
        ["Open with it", () => reopen("")],
        ["Delete the saved data", async () => {
          if (!confirm("Delete everything this application has saved in this browser? It cannot be undone.")) return;
          await (await databaseFor(id))?.clear();
          reopen("");
        }],
      ]);
    }
    runner.start();
  } catch (error) {
    console.error(error);
    showStopped("It could not start.", `${error}\n${error.stack ?? ""}`, kept, hasData);
  }
}
