// The page of an exported application (#329): `export-page.js` puts this in
// one HTML file with the scripts it needs, the machine and the application's
// world. The file is complete, so it runs from a disk, without a web server.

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

// A plain page over the application, which has no debugger to show: what
// went wrong, and what the person can do. Reloading starts the world the
// file holds, as it was exported.
function showStopped(message, report) {
  const page = document.createElement("div");
  page.className = "stopped";
  page.setAttribute("role", "alertdialog");
  page.innerHTML = `<h1></h1><p class="message"></p>
    <button type="button" class="restart">Restart</button>
    <button type="button" class="report">Save a report</button>
    <p class="note">The report is a text file with the error and the names of the
      functions that were running, for whoever made this application. Nothing is sent
      anywhere.</p>`;
  page.querySelector("h1").textContent = `${document.title} stopped`;
  page.querySelector(".message").textContent = message;
  page.querySelector(".restart").onclick = () => location.reload();
  page.querySelector(".report").onclick = () =>
    save("report.txt", report, "text/plain;charset=utf-8");
  document.body.replaceChildren(page);
  page.querySelector(".restart").focus();
}

export async function runApplication() {
  const surface = document.getElementById("surface");
  // Only an open page, one with the environment, has a bar.
  const bar = document.getElementById("bar");
  let runner;
  let written = "";
  const stopWith = (message, report) => {
    runner.stopped = true;
    showStopped(message, report);
  };
  try {
    const [machine, world] = await Promise.all([embedded("machine"), embedded("world")]);
    await init({ module_or_path: machine });
    runner = new Runner(new Quokka(world), surface, {
      host(what, args) {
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
        // Nothing keeps the journals here yet, and the world would keep
        // every entry until they are taken.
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
    runner.start();
  } catch (error) {
    console.error(error);
    showStopped("It could not start.", `${error}\n${error.stack ?? ""}`);
  }
}
