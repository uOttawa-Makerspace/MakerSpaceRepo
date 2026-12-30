// @vitest-environment happy-dom
import { describe, expect, it } from "vitest";

await import("../../../app/javascript/entrypoints/makes.js");

const load = () => document.dispatchEvent(new Event("turbo:load"));
const rows = () => document.querySelectorAll(".input-group");

describe("the new make form", () => {
  it("adds one gallery row for each click and removes it again", () => {
    document.body.innerHTML = `<div><div class="input-group">
      <input type="file"><button type="button" id="new-photo-input" data-remove-label="Remove"><i></i></button>
    </div></div>`;
    load();
    load();

    document.getElementById("new-photo-input").click();
    expect(rows()).toHaveLength(2);
    const remove = rows()[1].querySelector("button");
    expect(remove.getAttribute("aria-label")).toBe("Remove");
    remove.click();
    expect(rows()).toHaveLength(1);
  });

  it("leaves a page without the add button alone", () => {
    document.body.innerHTML = "<p>no form</p>";
    expect(load).not.toThrow();
  });
});
