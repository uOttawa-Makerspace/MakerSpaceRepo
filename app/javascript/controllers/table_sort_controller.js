import { Controller } from "@hotwired/stimulus";

// A column sorts as numbers when every cell that is not empty holds a number.
const NUMBER = /^-?\d+(\.\d+)?$/;

// A cell's sort key is its data-sort-as (a date is given there as UTC ISO 8601),
// or else its text. A row without a cell in the column sorts as an empty cell.
function sortKey(row, column) {
  const cell = /** @type {HTMLElement | undefined} */ (row.children[column]);
  if (!cell) return "";
  return (cell.dataset.sortAs || cell.innerText).trim();
}

function isNumberColumn(keys) {
  const filled = keys.filter((key) => key !== "");
  return filled.length > 0 && filled.every((key) => NUMBER.test(key));
}

// In a column of numbers, an empty cell is lower than every number.
function comparableKeys(keys) {
  if (!isNumberColumn(keys)) return keys.map((key) => key.toLowerCase());
  return keys.map((key) => (key === "" ? -Infinity : parseFloat(key)));
}

function compareKeys(a, b) {
  if (a < b) return -1;
  return a > b ? 1 : 0;
}

// Rows with equal keys keep their order in both directions.
function sortRows(body, column, sign) {
  const rows = [...body.children];
  const keys = comparableKeys(rows.map((row) => sortKey(row, column)));
  rows
    .map((row, i) => ({ row, key: keys[i] }))
    .sort((a, b) => sign * compareKeys(a.key, b.key))
    .forEach(({ row }) => body.appendChild(row));
}

// The header in use is the only one with aria-sort, which the arrow follows
// (stylesheets/table_sort.scss).
function mark(table, header, direction) {
  table
    .querySelectorAll("th[aria-sort]")
    .forEach((other) => other.removeAttribute("aria-sort"));
  header.setAttribute("aria-sort", direction);
}

// Sorts the rows of its table by the column of the header whose button was
// used (SortableHeaderComponent). Each column goes up on its first use and
// turns around on each use after that. It is put on the table itself or on an
// element around it; only the rows the page holds are sorted.
export default class extends Controller {
  sort(event) {
    const button = /** @type {HTMLElement} */ (event.currentTarget);
    const header = button.closest("th");
    const table = header.closest("table");
    const direction =
      header.dataset.lastDirection === "ascending" ? "descending" : "ascending";
    const sign = direction === "ascending" ? 1 : -1;

    header.dataset.lastDirection = direction;
    mark(table, header, direction);
    const column = [...header.parentElement.children].indexOf(header);
    table
      .querySelectorAll(":scope > tbody")
      .forEach((body) => sortRows(body, column, sign));
  }
}
