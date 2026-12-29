import { Turbo } from "@hotwired/turbo-rails";
import DataTable from "datatables.net-bs5";
import type { Config } from "datatables.net-bs5";
import "datatables.net-bs5/css/dataTables.bootstrap5.min.css";
import { dataTableOptions } from "./page_locale.js";

// A table that fails to build throws instead of showing an alert.
DataTable.ext.errMode = "throw";

// The DataTable of a page script's own table, with its texts in the page's
// language. A copy of the page, as Turbo keeps for going back to it, holds
// neither the table as it was served nor all its rows (see tabledata.js), so
// Turbo keeps no copy of the page: going back to it loads it again, like a
// first visit. A table already built is left as it is, and a page without the
// table builds nothing.
export function pageTable(
  table: Element | null | undefined,
  options: Config = {},
) {
  if (!table || DataTable.isDataTable(table)) return null;
  Turbo.cache.exemptPageFromCache();
  return new DataTable(table, dataTableOptions(table, options));
}
