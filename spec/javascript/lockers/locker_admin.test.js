// @vitest-environment happy-dom
import { describe, expect, it } from "vitest";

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

describe("locker admin page", () => {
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
