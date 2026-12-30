import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = [
    "input",
    "clearButton",
    "activeRow",
    "inactiveRow",
    "activeCount",
    "inactiveCount",
    "activeEmpty",
    "inactiveEmpty",
    "activeTableContainer",
    "inactiveTableContainer",
  ];
  declare readonly inputTarget: HTMLInputElement;
  declare readonly clearButtonTarget: HTMLElement;
  declare readonly hasClearButtonTarget: boolean;

  filter() {
    const query = this.inputTarget.value.trim().toLowerCase();

    // Toggle clear button
    if (this.hasClearButtonTarget) {
      this.clearButtonTarget.classList.toggle("d-none", query.length === 0);
    }

    this.filterList("active", query);
    this.filterList("inactive", query);
  }

  // Filters the rows of one list ("active" or "inactive") and updates its
  // count and no-match message, when the page has them.
  filterList(list: "active" | "inactive", query: string) {
    const rows = this.targets.findAll(`${list}Row`);
    const visible = showMatchingRows(rows, query);

    const count = this.targets.find(`${list}Count`);
    if (count) count.textContent = String(visible);

    const empty = this.targets.find(`${list}Empty`);
    const tableContainer = this.targets.find(`${list}TableContainer`);
    if (empty && tableContainer) {
      toggleEmptyMessage(
        empty,
        tableContainer,
        visible === 0 && rows.length > 0,
      );
    }
  }

  clear() {
    this.inputTarget.value = "";
    this.inputTarget.focus();
    this.filter();
  }
}

// Hides the rows whose text does not contain the query (every row matches an
// empty query) and returns how many stay visible: for an empty query, the
// number of rows the list has now.
function showMatchingRows(rows: Element[], query: string) {
  let visible = 0;
  rows.forEach((row) => {
    const match =
      query === "" || row.textContent!.toLowerCase().includes(query);
    row.classList.toggle("d-none", !match);
    if (match) visible++;
  });
  return visible;
}

// Shows the no-match message in place of the table, or the table in place of it.
function toggleEmptyMessage(
  empty: Element,
  tableContainer: Element,
  showEmpty: boolean,
) {
  empty.classList.toggle("d-none", !showEmpty);
  tableContainer.classList.toggle("d-none", showEmpty);
}
