// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

const tooltips = vi.hoisted(() => []);
vi.mock("bootstrap", () => ({
  Tooltip: class {
    constructor(el) {
      tooltips.push(el);
    }
  },
}));

await import("../../../app/javascript/entrypoints/locker_admin.js");

const $ = (id) => document.getElementById(id);

function load(html) {
  document.body.innerHTML = html;
  document.dispatchEvent(new Event("turbo:load"));
}

function toggle(el, checked) {
  el.checked = checked;
  el.dispatchEvent(new Event("change"));
}

beforeEach(() => {
  tooltips.length = 0;
});

describe("locker admin page", () => {
  it("starts a Bootstrap tooltip on each notes bubble", () => {
    load(`
      <span id="a" data-bs-toggle="tooltip" title="Note A"></span>
      <span id="b" data-bs-toggle="tooltip" title="Note B"></span>
      <span id="c" title="No tooltip"></span>`);

    expect(tooltips).toEqual([$("a"), $("b")]);
  });

  it("starts no tooltip when the page has no notes bubbles", () => {
    load(`<span title="plain"></span>`);

    expect(tooltips).toEqual([]);
  });

  it("enables the inline edits and size selects while the edit toggle is on", () => {
    load(`
      <input type="checkbox" id="lockerEditToggle">
      <input id="edit" class="locker-inline-edit" disabled>
      <select id="size" class="locker-variant-select" disabled></select>
      <input id="other" disabled>`);

    toggle($("lockerEditToggle"), true);
    expect($("edit").disabled).toBe(false);
    expect($("size").disabled).toBe(false);
    expect($("other").disabled).toBe(true);

    toggle($("lockerEditToggle"), false);
    expect($("edit").disabled).toBe(true);
    expect($("size").disabled).toBe(true);
  });

  it("leaves the inline edits alone on a page without the edit toggle", () => {
    load(`<input id="edit" class="locker-inline-edit" disabled>`);

    expect($("edit").disabled).toBe(true);
  });

  it("disables an indefinite checkbox's target on load when the box is checked", () => {
    load(`
      <input type="checkbox" id="checked" data-indefinite-target="until1" checked>
      <input id="until1" value="2026-12-31">
      <input type="checkbox" id="unchecked" data-indefinite-target="until2">
      <input id="until2" value="2027-01-31" disabled>`);

    expect($("until1").disabled).toBe(true);
    expect($("until1").value).toBe("2026-12-31");
    expect($("until2").disabled).toBe(false);
  });

  it("clears and disables the target when indefinite is checked, and only re-enables it when unchecked", () => {
    load(`
      <input type="checkbox" id="indefinite" data-indefinite-target="until">
      <input id="until" value="2026-12-31">`);

    toggle($("indefinite"), true);
    expect($("until").disabled).toBe(true);
    expect($("until").value).toBe("");

    $("until").value = "2027-03-01";
    toggle($("indefinite"), false);
    expect($("until").disabled).toBe(false);
    expect($("until").value).toBe("2027-03-01");
  });

  it("ignores an indefinite checkbox whose target is missing", () => {
    load(`
      <input type="checkbox" id="indefinite" data-indefinite-target="missing">
      <input id="until" value="2026-12-31">`);

    toggle($("indefinite"), true);
    expect($("until").disabled).toBe(false);
    expect($("until").value).toBe("2026-12-31");
  });
});
