// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

const { fadeOut } = await import("../../../app/javascript/src/effects.js");

const load = () => document.dispatchEvent(new Event("turbo:load"));
const $ = (id) => document.getElementById(id);

beforeEach(() => {
  document.body.innerHTML = "";
  vi.useFakeTimers();
});

describe("effects", () => {
  it("fadeOut lowers the opacity a step at a time until the element is clear, then stops", () => {
    document.body.innerHTML = '<i id="a"></i>';
    fadeOut($("a"), 1000);
    vi.advanceTimersByTime(10);
    expect(Number($("a").style.opacity)).toBeCloseTo(0.99);
    vi.advanceTimersByTime(2000);
    expect(Number($("a").style.opacity)).toBeLessThanOrEqual(0);
    expect(vi.getTimerCount()).toBe(0);
  });

  it("leaves a tile with fewer than two children alone when the pointer leaves", () => {
    document.body.innerHTML = `<div class="repository-container"><div><i id="a"></i></div></div>`;
    load();
    document
      .querySelector(".repository-container")
      .dispatchEvent(new Event("mouseleave"));
    vi.advanceTimersByTime(2000);
    expect($("a").style.opacity).toBe("");
    expect(vi.getTimerCount()).toBe(0);
  });

  it("shows the spinner when a report element outside a form starts a submit itself", () => {
    document.body.innerHTML = `<div class="repository_report" id="r"></div>
      <span class="spinner" style="display:none"></span>`;
    load();
    $("r").dispatchEvent(new Event("turbo:submit-start"));
    expect(document.querySelector(".spinner").style.display).toBe(
      "inline-block",
    );
  });
});
