// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

beforeEach(() => {
  vi.useFakeTimers();
  vi.resetModules();
});

const load = () => import("../../../app/javascript/entrypoints/kiosk.js");

describe("kiosk page", () => {
  it("hides the flash message six seconds after the page opens", async () => {
    document.body.innerHTML = '<div id="flash">Welcome</div>';
    await load();
    vi.advanceTimersByTime(5999);
    expect(document.getElementById("flash").hidden).toBe(false);
    vi.advanceTimersByTime(1);
    expect(document.getElementById("flash").getAttribute("hidden")).toBe(
      "true",
    );
  });

  it("does nothing when the page shows no flash message", async () => {
    document.body.innerHTML = "<p>kiosk</p>";
    await load();
    expect(() => vi.advanceTimersByTime(6000)).not.toThrow();
    expect(vi.getTimerCount()).toBe(0);
  });
});
