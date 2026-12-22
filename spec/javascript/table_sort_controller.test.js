// @vitest-environment happy-dom
import { Application } from "@hotwired/stimulus";
import { afterEach, describe, expect, it } from "vitest";
import TableSortController from "../../app/javascript/controllers/table_sort_controller.js";

let application;

afterEach(() => {
  application.stop();
  document.body.innerHTML = "";
});

const header = (text) =>
  `<th><button type="button" data-action="table-sort#sort">${text}<i></i></button></th>`;

const cell = (value) =>
  typeof value === "object"
    ? `<td data-sort-as="${value.key}">${value.text}</td>`
    : `<td>${value}</td>`;

const table = (rows, { id = "t", bodies = [rows] } = {}) => `
  <table id="${id}" data-controller="table-sort">
    <thead><tr>${header("A")}${header("B")}</tr></thead>
    ${bodies
      .map(
        (body) =>
          `<tbody>${body.map((r) => `<tr>${r.map(cell).join("")}</tr>`).join("")}</tbody>`,
      )
      .join("")}
  </table>`;

async function start(html) {
  document.body.innerHTML = html;
  application = Application.start();
  application.register("table-sort", TableSortController);
  await new Promise((resolve) => setTimeout(resolve, 0));
}

const column = (n = 0, id = "t") =>
  [...document.querySelectorAll(`#${id} tbody tr`)].map(
    (tr) => tr.cells[n]?.textContent,
  );

const sort = (name, id = "t") =>
  [...document.querySelectorAll(`#${id} thead button`)]
    .find((button) => button.textContent === name)
    .click();

const sorted = (id = "t") =>
  [...document.querySelectorAll(`#${id} thead th`)].map((th) =>
    th.getAttribute("aria-sort"),
  );

const rows = (values) => values.map((value) => [value, "x"]);

describe("table-sort", () => {
  it("sorts going up on the first use, then down, then up again", async () => {
    await start(table(rows(["pear", "Apple", "mango"])));

    sort("A");
    expect(column()).toEqual(["Apple", "mango", "pear"]);
    sort("A");
    expect(column()).toEqual(["pear", "mango", "Apple"]);
    sort("A");
    expect(column()).toEqual(["Apple", "mango", "pear"]);
  });

  it("marks only the header in use with its direction", async () => {
    await start(table(rows(["b", "a"])));

    sort("A");
    expect(sorted()).toEqual(["ascending", null]);
    sort("A");
    expect(sorted()).toEqual(["descending", null]);
    sort("B");
    expect(sorted()).toEqual([null, "ascending"]);
  });

  it("sorts by the column of the header, moving whole rows", async () => {
    await start(
      table([
        ["one", "c"],
        ["two", "a"],
        ["three", "b"],
      ]),
    );

    sort("B");
    expect(column(0)).toEqual(["two", "three", "one"]);
    expect(column(1)).toEqual(["a", "b", "c"]);
  });

  it("keeps a direction for each column", async () => {
    await start(
      table([
        ["b", "y"],
        ["a", "z"],
      ]),
    );

    sort("A");
    sort("B");
    expect(column(1)).toEqual(["y", "z"]);
    sort("A");
    expect(column(0)).toEqual(["b", "a"]);
    expect(sorted()).toEqual(["descending", null]);
  });

  it("keeps rows with equal keys in their order, both ways", async () => {
    await start(
      table([
        ["x", "1"],
        ["X", "2"],
        ["a", "3"],
        ["x", "4"],
      ]),
    );

    sort("A");
    expect(column(1)).toEqual(["3", "1", "2", "4"]);
    sort("A");
    expect(column(1)).toEqual(["1", "2", "4", "3"]);
  });

  it("sorts a column of numbers by value, empty cells lowest", async () => {
    await start(table(rows(["9", "10", "", "-1.5", "100", "2.25"])));

    sort("A");
    expect(column()).toEqual(["", "-1.5", "2.25", "9", "10", "100"]);
    sort("A");
    expect(column()).toEqual(["100", "10", "9", "2.25", "-1.5", ""]);
  });

  it("keeps rows with equal numbers in their order, both ways", async () => {
    await start(
      table([
        ["2", "a"],
        ["1", "b"],
        ["2.0", "c"],
      ]),
    );

    sort("A");
    expect(column(1)).toEqual(["b", "a", "c"]);
    sort("A");
    expect(column(1)).toEqual(["a", "c", "b"]);
  });

  it("sorts a column as text when any cell is not a number", async () => {
    await start(table(rows(["9", "10", "n/a", "", "2"])));

    sort("A");
    expect(column()).toEqual(["", "10", "2", "9", "n/a"]);
  });

  it("sorts by the sort key a cell gives, and by its text when the key is empty", async () => {
    await start(
      table(
        rows([
          { key: "2026-03-01", text: "1 mars" },
          { key: "2025-12-20", text: "20 déc." },
          { key: "", text: "0" },
        ]),
      ),
    );

    sort("A");
    expect(column()).toEqual(["0", "20 déc.", "1 mars"]);
  });

  it("sorts a row without a cell in the column as an empty cell", async () => {
    await start(table([["a", "2"], ["b"], ["c", "1"]]));

    sort("B");
    expect(column(0)).toEqual(["b", "c", "a"]);
  });

  it("sorts the rows within each body of its own table only", async () => {
    await start(
      table([], {
        bodies: [rows(["b", "a"]), rows(["d", "c"])],
      }) + table(rows(["z", "y"]), { id: "u" }),
    );

    sort("A");
    expect(column()).toEqual(["a", "b", "c", "d"]);
    expect(column(0, "u")).toEqual(["z", "y"]);
    expect(sorted("u")).toEqual([null, null]);
  });

  it("works from a box around the table", async () => {
    await start(`<div data-controller="table-sort">
      <table id="t"><thead><tr>${header("A")}</tr></thead>
      <tbody><tr><td>b</td></tr><tr><td>a</td></tr></tbody></table></div>`);

    sort("A");
    expect(column()).toEqual(["a", "b"]);
  });
});
