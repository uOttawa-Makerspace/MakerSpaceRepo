import { Controller } from "@hotwired/stimulus";

// A column sorts as numbers when every cell that is not empty holds a number.
const NUMBER = /^-?\d+(\.\d+)?$/;

// A cell's sort key is its data-sort-as (a date is given there as UTC ISO 8601),
// or else its text. A row without a cell in the column sorts as an empty cell.
function sortKey(row: Element, column: number) {
  const cell = row.children[column] as HTMLElement | undefined;
  if (!cell) return "";
  return (cell.dataset.sortAs || cell.innerText).trim();
}

function isNumberColumn(keys: string[]) {
  const filled = keys.filter((key) => key !== "");
  return filled.length > 0 && filled.every((key) => NUMBER.test(key));
}

function compareNumbers(a: number, b: number) {
  if (a < b) return -1;
  return a > b ? 1 : 0;
}

// Texts compare as the page's language orders them, ignoring case: an accented
// letter sorts beside its plain one, and a number inside a text counts by its
// value.
function textOrder() {
  return new Intl.Collator(document.documentElement.lang || undefined, {
    sensitivity: "accent",
    numeric: true,
  }).compare;
}

// Each compare takes the values that come with it. Declared as a method, so
// that the number and the text comparison both fit.
interface Comparison {
  values: (string | number)[];
  compare(a: string | number, b: string | number): number;
}

// The keys of a column in the form they are compared in, and how to compare
// them. An empty cell is lower than every number, and than every text.
function comparison(keys: string[]): Comparison {
  if (!isNumberColumn(keys)) return { values: keys, compare: textOrder() };
  const values = keys.map((key) => (key === "" ? -Infinity : parseFloat(key)));
  return { values, compare: compareNumbers };
}

// Rows with equal keys keep their order in both directions.
function sortRows(body: Element, column: number, sign: number) {
  const rows = [...body.children];
  const { values, compare } = comparison(
    rows.map((row) => sortKey(row, column)),
  );
  rows
    .map((row, i) => ({ row, key: values[i] }))
    .sort((a, b) => sign * compare(a.key, b.key))
    .forEach(({ row }) => body.appendChild(row));
}

// The header in use is the only one with aria-sort, which the arrow follows
// (stylesheets/table_sort.scss).
function mark(table: Element, header: Element, direction: string) {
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
  sort(event: Event) {
    const button = event.currentTarget as HTMLElement;
    const header = button.closest("th")!;
    const table = header.closest("table")!;
    const direction =
      header.dataset.lastDirection === "ascending" ? "descending" : "ascending";
    const sign = direction === "ascending" ? 1 : -1;

    header.dataset.lastDirection = direction;
    mark(table, header, direction);
    const column = [...header.parentElement!.children].indexOf(header);
    table
      .querySelectorAll(":scope > tbody")
      .forEach((body) => sortRows(body, column, sign));
  }
}
