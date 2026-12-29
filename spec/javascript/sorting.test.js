// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

await import("../../app/javascript/src/sorting.js");

const table = (rows) => `
  <table class="t"><tbody>
    <tr><th>head</th></tr>
    ${rows.map((r) => `<tr><td>${r}</td><td>x</td></tr>`).join("")}
  </tbody></table>`;

describe("findSession", () => {
  beforeEach(() => {
    document.body.innerHTML = `<input id="query" value="">
      <input id="other" value="">${table(["Alpha", "Beta", "alphabet"])}`;
  });

  const visible = () =>
    [...document.querySelectorAll(".t tr")]
      .slice(1)
      .filter((tr) => tr.style.display !== "none")
      .map((tr) => tr.querySelector("td").textContent);

  it("hides the rows that do not match, ignoring case and keeping the header", () => {
    document.getElementById("query").value = "alph";
    window.findSession("t");
    expect(visible()).toEqual(["Alpha", "alphabet"]);
    expect(document.querySelector(".t tr").style.display).not.toBe("none");
  });

  it("matches any cell in the row", () => {
    document.getElementById("query").value = "x";
    window.findSession("t");
    expect(visible()).toHaveLength(3);
  });

  it("shows every row again for an empty filter", () => {
    document.getElementById("query").value = "beta";
    window.findSession("t");
    document.getElementById("query").value = "";
    window.findSession("t");
    expect(visible()).toHaveLength(3);
  });

  it("reads the filter from another input when asked", () => {
    document.getElementById("other").value = "beta";
    window.findSession("t", "other");
    expect(visible()).toEqual(["Beta"]);
  });
});

describe("selectAll", () => {
  it("ticks every box, then clears them on the next call", () => {
    document.body.innerHTML = `<table id="tbl"><tr><td>
      <input type="checkbox"><input type="checkbox"></td></tr></table>`;
    const boxes = () =>
      [...document.querySelectorAll("#tbl input")].map((b) => b.checked);

    expect(window.selectAll("tbl")).toBe(false);
    expect(boxes().every(Boolean)).toBe(true);
    window.selectAll("tbl");
    expect(boxes().some(Boolean)).toBe(false);
    window.selectAll("tbl");
    expect(boxes().every(Boolean)).toBe(true);
  });
});

describe("findSession (cell markup and rows without cells)", () => {
  it("matches the markup of a cell, not only its text", () => {
    document.body.innerHTML = `<input id="query" value="profile">
      <table class="t"><tbody><tr><th>head</th></tr>
      <tr><td><a href="/profile/ann">Ann</a></td></tr>
      <tr><td>Bob</td></tr></tbody></table>`;
    window.findSession("t");
    const shown = [...document.querySelectorAll(".t tr")]
      .slice(1)
      .map((tr) => tr.style.display);
    expect(shown).toEqual(["", "none"]);
  });

  it("hides a row without cells even for an empty filter", () => {
    document.body.innerHTML = `<input id="query" value="">
      <table class="t"><tbody><tr><th>head</th></tr>
      <tr><th>group</th></tr>
      <tr><td>Bob</td></tr></tbody></table>`;
    window.findSession("t");
    const shown = [...document.querySelectorAll(".t tr")].map(
      (tr) => tr.style.display,
    );
    expect(shown).toEqual(["", "none", ""]);
  });

  it("treats the first row as the header even when it holds cells", () => {
    document.body.innerHTML = `<input id="query" value="zzz">
      <table class="t"><tbody><tr><td>Ann</td></tr>
      <tr><td>Bob</td></tr></tbody></table>`;
    window.findSession("t");
    const shown = [...document.querySelectorAll(".t tr")].map(
      (tr) => tr.style.display,
    );
    expect(shown).toEqual(["", "none"]);
  });

  it("throws when the table is not on the page", () => {
    document.body.innerHTML = `<input id="query" value="a">`;
    expect(() => window.findSession("t")).toThrow();
  });
});

// Each example loads the script afresh.
describe("selectAll (fresh page)", () => {
  beforeEach(async () => {
    vi.resetModules();
    await import("../../app/javascript/src/sorting.js");
  });

  const boxes = (id) =>
    [...document.querySelectorAll(`#${id} input`)].map((b) => b.checked);

  it("shares one direction between every table on the page", () => {
    document.body.innerHTML = `
      <table id="one"><tr><td><input type="checkbox"></td></tr></table>
      <table id="two"><tr><td><input type="checkbox" checked></td></tr></table>`;
    window.selectAll("one");
    expect(boxes("one")).toEqual([true]);
    window.selectAll("two");
    expect(boxes("two")).toEqual([false]);
    expect(boxes("one")).toEqual([true]);
  });

  it("ticks every input of the table, whatever its type", () => {
    document.body.innerHTML = `<table id="one"><tr><td>
      <input type="checkbox"><input type="radio" name="r"><input type="checkbox" checked>
      </td></tr></table>`;
    window.selectAll("one");
    expect(boxes("one")).toEqual([true, true, true]);
  });

  it("throws for a missing table and keeps the direction", () => {
    document.body.innerHTML = `<table id="one"><tr><td><input type="checkbox"></td></tr></table>`;
    expect(() => window.selectAll("gone")).toThrow();
    window.selectAll("one");
    expect(boxes("one")).toEqual([true]);
  });
});
