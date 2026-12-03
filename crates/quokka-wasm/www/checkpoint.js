// When a stored world is saved again (#209, #221). A checkpoint is a
// snapshot of the whole world, which costs the page a few frames, so it is
// taken when the world has been idle a moment (IDLE_MS after the last
// change), and the moment is pushed back by every change: a debounce.
// A debounce alone never fires while changes keep coming, and a game's
// tile changes the world every frame, so a checkpoint is also due at the
// latest CEILING_MS after the first change it would save, as lodash's
// `debounce` does with `maxWait`.
export const IDLE_MS = 1500;
export const CEILING_MS = 30000;

// Milliseconds from NOW until the checkpoint is due, for a world changed
// first at UNSAVED_SINCE and not saved since (both from one clock).
export function checkpointDelay(now, unsavedSince) {
  return Math.max(0, Math.min(IDLE_MS, unsavedSince + CEILING_MS - now));
}
