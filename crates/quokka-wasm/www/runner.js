// A world running in a page: its machine, called in slices, and the view
// that draws what it says. The environment's page (index.html) keeps the
// world in the browser's storage around this; an exported application's page
// (application.js) is little more than this.
//
// The world runs while it has something to do and is left alone when it
// waits for the person: an event, or a timer that comes due, starts it again.

import { View } from "./renderer.js";

// How long a slice may hold the page: about half a frame at 60 Hz. The
// budget is in steps, not milliseconds (docs/design.md, "Slices"), and
// is sized from how long the last slice took.
const TARGET_MS = 8;

export class Runner {
  // VM is the machine and SURFACE the element the view fills. HOOKS are the
  // page's, each optional: `posted()` after an event went to the world,
  // `sliced(output, more)` after each slice, with what the world wrote,
  // `idle()` when it has nothing left to do, `failed(error)` when the machine
  // itself failed, and `host(what, args)` for a message to the page.
  constructor(vm, surface, hooks = {}) {
    this.vm = vm;
    this.hooks = hooks;
    this.pumping = false;
    // Given up: the machine failed, or the page let go of this world.
    this.stopped = false;
    this.steps = 20000;
    // Whether an event was posted while a slice's messages were applied:
    // the view posts some itself, `(:resend)` among them (#240).
    this.eventPosted = false;
    // The longest a slice with a collection in it has taken: an upper
    // bound on the collector's pause, and the figure the plan for the
    // collector waits on (a generational one once a pause passes 16 ms,
    // #86). Said in the console when it grows, with the size of the
    // world that caused it.
    this.worstPause = 0;
    this.view = new View(surface, (event) => {
      this.vm.post_event(event);
      if (hooks.posted) hooks.posted();
      this.eventPosted = true;
      this.pump();
    });
    this.view.host = hooks.host;
  }

  // Start the command loop.
  start() {
    this.vm.start("%RUN-ENVIRONMENT");
    this.pump();
  }

  // Run slices until the world is idle: waiting for the person.
  pump() {
    if (this.pumping || this.stopped) return;
    this.pumping = true;
    setTimeout(() => this.step(), 0);
  }

  // Stop what is running; the command loop starts again and redraws from
  // its records (docs/display.md, decision 6).
  interrupt() {
    if (this.stopped) return;
    this.vm.interrupt();
    this.view.forgetReports();
    this.pump();
  }

  step() {
    if (this.stopped) {
      this.pumping = false;
      return;
    }
    const { vm, hooks } = this;
    const before = performance.now();
    const collected = vm.collections();
    let more;
    this.eventPosted = false;
    try {
      more = vm.run(this.steps);
    } catch (error) {
      this.pumping = false;
      this.stopped = true;
      console.error(error);
      if (hooks.failed) hooks.failed(error);
      return;
    }
    const took = performance.now() - before;
    if (vm.collections() > collected && took > this.worstPause) {
      this.worstPause = took;
      const words = vm.live_words();
      (took > 16 ? console.warn : console.info)(
        `a slice with a collection took ${took.toFixed(1)} ms; ${words} words alive`);
    }
    const messages = vm.take_messages();
    try {
      if (messages) this.view.apply(messages);
    } catch (error) {
      // Drawing failed, not the world: say so and keep it running.
      console.error("the page could not draw", error);
    }
    if (hooks.sliced) hooks.sliced(vm.take_output(), more);
    // An event the view posted while it applied this slice's messages
    // found the pump running, and the slice that would take it is this
    // one's next; without it, the world went idle with the event unread
    // until the person did something (#240).
    if (more || this.eventPosted) {
      const scale = Math.min(2, Math.max(0.5, TARGET_MS / Math.max(took, 0.1)));
      this.steps = Math.min(5_000_000, Math.max(1000, Math.round(this.steps * scale)));
      setTimeout(() => this.step(), 0);
    } else {
      this.pumping = false;
      // A process asleep on a timer: run the world again when it is
      // due (#147). The world has no clock; the page's is the time.
      const wait = vm.next_timer();
      if (wait >= 0) setTimeout(() => this.pump(), wait);
      if (hooks.idle) hooks.idle();
    }
  }
}
