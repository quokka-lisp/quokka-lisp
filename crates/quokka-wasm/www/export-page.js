// A system as one HTML file (#329): `(:export-page file system open (name
// text)...)` from the world, with the files *Export System* writes.
//
// The files are loaded into a new world in a second machine, and that world
// is saved, so what the page holds is what the files say and nothing else of
// the world the person works in. The new world is `application.qi`, without
// the environment, or for an open page `world.qi`, as a new world is. The
// HTML file then holds that world, the machine as WebAssembly and the page's
// own scripts, and needs nothing else: not a server, not the network.

import { isSym, print, readAll } from "./sexp.js";

// The scripts an exported page runs, each after those it imports.
export const SCRIPTS = ["sexp.js", "delimiters.js", "zip.js", "renderer.js", "runner.js",
                        "kept.js", "pkg/quokka_wasm.js", "application.js"];
const MACHINE = "pkg/quokka_wasm_bg.wasm";

const nameOf = (path) => path.split("/").pop();

// SOURCES, a list of [path, text] of ES modules, as one script. A module in a
// file opened from a disk may not import another file (the browser takes each
// for another site), so each becomes a function that is called once and
// answers what the module exports, which is how bundlers have always done it
// (Browserify's and CommonJS's). It knows the forms of `import` and `export`
// these files use, and refuses any other.
export function bundle(sources) {
  const parts = sources.map(([path, text]) => {
    const exported = [];
    const body = text
      .replace(/^import ([\s\S]*?) from "([^"]+)";$/gm, (_, names, from) => {
        const list = names.trim().replace(/^(\w+), \{/, "{ default as $1,")
          .replace(/^(\w+)$/, "{ default as $1 }").replace(/\bas\b/g, ":").replace(/ :/g, ":");
        return `const ${list} = modules["${nameOf(from)}"];`;
      })
      .replace(/^export ((?:async )?(?:function\*?|class|const) (\w+))/gm, (_, declared, name) => {
        exported.push(name);
        return declared;
      })
      .replace(/^export \{ (.*) \};$/gm, (_, names) => {
        for (const one of names.split(", ")) {
          const [name, as = name] = one.split(" as ");
          exported.push(`${as}: ${name}`);
        }
        return "";
      });
    const left = /^(?:import|export)\b.*$/m.exec(body);
    if (left) throw new Error(`${path}: cannot bundle "${left[0]}"`);
    return `modules["${nameOf(path)}"] = (() => {\n${body}\nreturn { ${exported.join(", ")} };\n})();\n`;
  });
  return `const modules = {};\n${parts.join("\n")}`;
}

// Text inside a script element ends at the first `</script`, whatever the
// script means by it, and `<!--` begins a comment there. In a string or a
// regular expression a backslash before the second character changes nothing.
const inScript = (text) => text.replace(/<(?=\/script|!--)/gi, "<\\");
const inHtml = (text) => text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;");

export async function packed(bytes) {
  const stream = new Blob([bytes]).stream().pipeThrough(new CompressionStream("gzip"));
  const zipped = new Uint8Array(await new Response(stream).arrayBuffer());
  let text = "";
  // A call takes a bounded number of arguments.
  for (let at = 0; at < zipped.length; at += 0x8000) {
    text += String.fromCharCode(...zipped.subarray(at, at + 0x8000));
  }
  return btoa(text);
}

// The page. STYLE is the environment page's own, so that the application
// looks as it did there, and ID what the browser keeps its data under.
export async function pageOf({ title, id, open, style, sources, machine, world }) {
  const bar = `<div id="bar"><span>${inHtml(title)}</span><span class="space"></span>
      <button type="button" class="stop" title="Stop the running form (Cmd-. or Ctrl-.)">Stop</button>
      <button type="button" class="save" title="Download this world as a file, which Quokka can open">Download</button></div>`;
  return `<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <meta name="application-id" content="${inHtml(id)}" />
    <title>${inHtml(title)}</title>
    <style>${style}
      .stopped { max-width: 560px; margin: 15vh auto; padding: 0 16px; }
      .stopped h1 { font-size: 20px; font-weight: 600; }
      .stopped .message { white-space: pre-wrap; overflow-wrap: anywhere; }
      .stopped .note { color: var(--q-dim); font-size: 12px; }
      .notice { display: flex; align-items: center; gap: 10px; padding: 6px 12px;
                border-bottom: 1px solid var(--q-rule); }
      .notice .text { flex: 1; }
    </style>
  </head>
  <body>
    ${open ? bar : ""}
    <div id="surface"></div>
    <script type="application/octet-stream" id="machine">${await packed(machine)}</script>
    <script type="application/octet-stream" id="world">${await packed(world)}</script>
    <script type="module">
${inScript(bundle(sources))}
await modules["application.js"].runApplication();
    </script>
  </body>
</html>
`;
}

// Load FILES, an export's, into the new world IMAGE, and answer that world
// saved, ready to start with SYSTEM's main view, and the application's id. An
// error says why the program does not load alone. PAUSE is awaited between
// slices, with how many milliseconds to wait, so that the page this runs in
// goes on meanwhile. After LIMIT milliseconds the program is taken for one
// that never ends: the person's Stop reaches their own world and not this one.
export async function installed(Quokka, image, system, files, pause, limit = 120_000) {
  const vm = new Quokka(image);
  const started = Date.now();
  const ask = async (form) => {
    vm.submit(form);
    while (vm.busy()) {
      const more = vm.run(500_000);
      if (!vm.busy()) break;
      // Idle, but not done: asleep on a timer, or waiting for a person, and
      // there is none here.
      const wait = more ? 0 : vm.next_timer();
      if (wait < 0) throw new Error("it waits, as it loads, for something that never comes");
      if (Date.now() - started > limit) {
        throw new Error(`it had not finished loading after ${limit / 1000} seconds`);
      }
      await pause(Math.min(wait, 1000));
    }
    return vm.take_output();
  };
  try {
    const said = await ask(`(quokka::%install-application ${print(system)} '${print(files)})`);
    const answer = await ask("(quokka::%installation-outcome)");
    const outcome = readAll(answer).pop();
    if (typeof outcome === "string") throw new Error(outcome);
    // Neither installed nor an error it could catch: the machine gave up.
    if (!isSym(outcome?.[0], "installed")) throw new Error(said.trim() || "it did not load");
    return { world: vm.save(), id: outcome[1] };
  } finally {
    vm.free();
  }
}

// The whole of it, in a browser: the parts fetched from beside this page.
export async function exportPage(Quokka, system, open, files) {
  const fetched = async (path) => {
    const response = await fetch(new URL(path, import.meta.url));
    if (!response.ok) throw new Error(`${path}: ${response.status}`);
    return response;
  };
  const bytes = async (path) => new Uint8Array(await (await fetched(path)).arrayBuffer());
  const [image, machine, ...texts] = await Promise.all([
    bytes(open ? "world.qi" : "application.qi"),
    bytes(MACHINE),
    ...SCRIPTS.map(async (path) => (await fetched(path)).text()),
  ]);
  const { world, id } = await installed(Quokka, image, system, files,
                                        (ms) => new Promise((resume) => setTimeout(resume, ms)));
  return pageOf({
    title: system, id, open, machine, world,
    style: document.querySelector("style").textContent,
    sources: SCRIPTS.map((path, i) => [path, texts[i]]),
  });
}
