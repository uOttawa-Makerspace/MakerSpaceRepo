import { expect } from "vitest";

// Bootstrap ends a fade, hides a toast or shows a hint on a timer of its own.
// A timer still pending when a test file ends fires after Vitest has taken the
// page down: the Event it builds is then Node's, which happy-dom refuses, and
// the run reports an unhandled error, only now and then and often in another
// file. This watches the timers Bootstrap starts (told apart by their caller)
// and, at the end of the file, runs the ones still pending: a timer that
// builds an Event would have failed after the teardown, so the file fails now,
// with the timers named. Timers the app or a test starts are left alone, and
// fake timers replace this wrapper while they are on.

const BOOTSTRAP = /[\\/]node_modules[\\/]bootstrap[\\/]/;

class EventAfterTeardown extends Error {}

// Whether the timer, run once the page is gone, would still build an Event.
const buildsEvent = (callback) => {
  const { Event } = globalThis;
  globalThis.Event = function () {
    throw new EventAfterTeardown();
  };
  try {
    callback();
    return false;
  } catch {
    return true;
  } finally {
    globalThis.Event = Event;
  }
};

const failure = (timers) =>
  [
    "Bootstrap timers were still pending when this test file ended:",
    ...timers.map((timer) => `  - ${timer}`),
    "They would fire after the page is taken down and fail a later run at random.",
    "Call disposeBootstrapComponents (app/javascript/src/bootstrap_components.js) in afterEach,",
    "or wait for the component's shown or hidden event before the example ends.",
  ].join("\n");

// Starts watching; the returned function stops, and throws if a Bootstrap
// timer left pending would still act on the page.
export function watchBootstrapTimers() {
  const { setTimeout, clearTimeout } = globalThis;
  const pending = new Map();

  globalThis.setTimeout = (callback, delay, ...args) => {
    const caller = new Error().stack.split("\n")[2] ?? "";
    if (!BOOTSTRAP.test(caller)) return setTimeout(callback, delay, ...args);
    const run = () => callback(...args);
    const id = setTimeout(() => pending.delete(id) && run(), delay);
    const name = caller.trim().replace(/^at (\S+) .*$/, "$1");
    const test = expect.getState().currentTestName;
    pending.set(id, { run, timer: `${name}, ${delay} ms, from "${test}"` });
    return id;
  };
  globalThis.clearTimeout = (id) => {
    pending.delete(id);
    clearTimeout(id);
  };

  return function stopWatchingBootstrapTimers() {
    Object.assign(globalThis, { setTimeout, clearTimeout });
    pending.forEach((_, id) => clearTimeout(id));
    const left = [...pending.values()].filter(({ run }) => buildsEvent(run));
    if (left.length) throw new Error(failure(left.map(({ timer }) => timer)));
  };
}
