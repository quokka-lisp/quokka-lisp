// Checks a snapshot before the page switches to it, by loading it in a
// machine of its own (#221). Loading it back is most of a checkpoint's
// cost, 32 ms for a fresh world and more as it grows, and here it is spent
// off the page's thread, so a game's frames do not wait for it.
import init, { Quokka } from "./pkg/quokka_wasm.js";

const ready = init();

onmessage = async ({ data: { id, bytes } }) => {
  try {
    await ready;
  } catch (error) {
    // No machine here: the page checks the snapshot itself.
    postMessage({ id, ok: false, unavailable: true, error: String(error) });
    return;
  }
  try {
    // Freed at once: a world's heap in this worker's memory, which wasm
    // never gives back, would otherwise wait for the collector.
    new Quokka(bytes).free();
    postMessage({ id, ok: true });
  } catch (error) {
    postMessage({ id, ok: false, error: String(error) });
  }
};
