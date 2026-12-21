// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("datatables.net-bs5/css/dataTables.bootstrap5.min.css", () => ({}));

await import("../../../app/javascript/entrypoints/locker_rentals.js");

const load = () => document.dispatchEvent(new Event("turbo:load"));
const $ = (id) => document.getElementById(id);

beforeEach(() => {
  document.body.innerHTML = "";
});

describe("requested as", () => {
  beforeEach(() => {
    document.body.innerHTML = `
      <select id="locker_rental_requested_as">
        <option value="student">Student</option><option value="staff">Staff</option>
      </select>
      <div id="repo-select" disabled></div>`;
    load();
  });

  it("shows the course field for a student on load", () => {
    expect($("repo-select").hidden).toBe(false);
    expect($("repo-select").hasAttribute("disabled")).toBe(false);
  });

  it("hides and disables it for anyone else, and restores it for a student", () => {
    const select = $("locker_rental_requested_as");
    select.value = "staff";
    select.dispatchEvent(new Event("change"));
    expect($("repo-select").hidden).toBe(true);
    expect($("repo-select").hasAttribute("disabled")).toBe(true);

    select.value = "student";
    select.dispatchEvent(new Event("change"));
    expect($("repo-select").hidden).toBe(false);
    expect($("repo-select").hasAttribute("disabled")).toBe(false);
  });

  it("is left alone when only one of the two fields is on the page", () => {
    document.body.innerHTML =
      '<select id="locker_rental_requested_as"></select>';
    expect(load).not.toThrow();
  });
});
