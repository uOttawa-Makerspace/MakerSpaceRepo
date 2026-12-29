// Builds a DataTable for each table marked data-datatable on every page load.
// DataTables is downloaded the first time a page has such a table, not with
// the application script every page loads. pageTable keeps no Turbo copy of
// the page and leaves a table already built as it is; a table gone from the
// page before DataTables arrived is not built.
document.addEventListener("turbo:load", async function () {
  const tables = document.body.querySelectorAll("[data-datatable]");
  if (tables.length === 0) return;
  const { pageTable } = await import("./page_table.js");
  tables.forEach((el) => {
    if (el.isConnected) pageTable(el);
  });
});
