import { Controller } from "@hotwired/stimulus";
import "datatables.net-bs5/css/dataTables.bootstrap5.min.css";
import { pageTable } from "../src/page_table.js";

// Stimulus defines the target accessors at runtime; this tells the type checker.
const TypedController = /** @type {new () => Controller<HTMLElement> & {
  tableTarget: HTMLTableElement,
}} */ (/** @type {unknown} */ (Controller));

// A table that DataTables sorts, searches and pages, for as long as it is on
// the page. The controller sits on an element around the table: DataTables
// moves the table into markup of its own, which would disconnect a controller
// on the table itself. A Turbo Stream that replaces this element (a live
// update) or a visit that replaces the page destroys the old table with its
// element, and the new element builds its own table, so no table is ever
// built twice or built from a page that is gone.
export default class extends TypedController {
  static targets = ["table"];

  connect() {
    this.dataTable = pageTable(this.tableTarget);
  }

  disconnect() {
    this.dataTable?.destroy();
    this.dataTable = null;
  }
}
