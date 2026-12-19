// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Toast } from "bootstrap";

import { disposeBootstrapComponents } from "../../app/javascript/src/bootstrap_components.js";
import { watchBootstrapTimers } from "./bootstrap_timers.js";

// The guard the setup file runs for every test file, watched here on its own,
// so the timers each example leaves are this watcher's and not the file's.
describe("the guard against Bootstrap timers left running", () => {
  let stopWatching;
  beforeEach(() => {
    stopWatching = watchBootstrapTimers();
    document.body.innerHTML = '<div class="toast fade"></div>';
  });
  afterEach(() => {
    disposeBootstrapComponents();
    document.body.replaceChildren();
  });

  const showToast = () =>
    Toast.getOrCreateInstance(document.querySelector(".toast")).show();

  it("fails, naming the timer and the fix, when a toast is left fading in", () => {
    showToast();

    expect(stopWatching).toThrow(
      /still pending[\s\S]*executeAfterTransition, 5 ms, from ".*left fading in"[\s\S]*disposeBootstrapComponents[\s\S]*shown or hidden event/,
    );
  });

  it("passes once the toast's components are disposed", () => {
    showToast();
    disposeBootstrapComponents();

    expect(stopWatching).not.toThrow();
  });

  it("passes once a toast that hides itself has sent its hidden event", async () => {
    const toast = document.querySelector(".toast");
    const hidden = new Promise((resolve) =>
      toast.addEventListener("hidden.bs.toast", resolve),
    );
    Toast.getOrCreateInstance(toast, { delay: 10 }).show();
    await hidden;

    expect(stopWatching).not.toThrow();
  });

  it("leaves the timers the app or a test starts alone", () => {
    const tick = () => document.dispatchEvent(new Event("tick"));
    const timer = setTimeout(tick, 60_000);

    expect(stopWatching).not.toThrow();
    clearTimeout(timer);
  });

  it("leaves Bootstrap timers under fake timers to the fake clock", () => {
    vi.useFakeTimers();
    showToast();
    vi.useRealTimers();

    expect(stopWatching).not.toThrow();
  });
});
