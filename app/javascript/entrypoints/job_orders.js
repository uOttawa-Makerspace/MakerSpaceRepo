import DataTable from "datatables.net-bs5";
import "datatables.net-bs5/css/dataTables.bootstrap5.min.css";
import { onEveryPageLoad } from "../src/on_page.js";
import { pageTable } from "../src/page_table.js";

// Hides rows submitted more than the computed number of days ago. Registered
// once per admin page visit; it reads the current value on every redraw.
function submittedWithinComputedDays(settings, _data, dataIndex) {
  const daysField = document.getElementById("computed_days");
  if (!daysField) return true;

  // The submitted cell is localised text; its data-sort attribute holds the
  // machine-readable timestamp. Keep rows whose timestamp cannot be read.
  const cell = new DataTable.Api(settings).cell(dataIndex, 4).node();
  const date = new Date(cell?.dataset.sort);
  if (Number.isNaN(date.getTime())) return true;

  const diffDays = Math.floor((new Date() - date) / (1000 * 60 * 60 * 24));
  return diffDays <= parseInt(daysField.value);
}

function removeDateFilter() {
  const index = DataTable.ext.search.indexOf(submittedWithinComputedDays);
  if (index !== -1) DataTable.ext.search.splice(index, 1);
}

// The order a table opens in: newest submitted first, by the header marked
// data-sort-default, so orders sit at their real dates whatever their ids
// (imported print orders have higher ids than newer orders). A table without
// that header opens on its fourth column, newest first.
export function defaultOrder(table) {
  const headers = [...table.querySelectorAll("thead th")];
  const index = headers.findIndex((th) => th.dataset.sortDefault);
  if (index === -1) return [[3, "desc"]];
  return [[index, headers[index].dataset.sortDefault]];
}

// Days since the start of the current semester: January 1, May 1 or September 1.
function daysSinceMostRecentSemesterStart() {
  const today = new Date();
  const startMonth = [8, 4, 0].find((month) => month <= today.getMonth());
  const start = new Date(today.getFullYear(), startMonth, 1);
  return Math.floor((today - start) / (1000 * 60 * 60 * 24));
}

function computedDaysFor(range) {
  if (range === "all") return "1000000"; // good enough :-)
  if (range === "semester") return daysSinceMostRecentSemesterStart();
  return range;
}

function handleDateRangeChange(radio) {
  document.getElementById("computed_days").value = computedDaysFor(radio.value);
}

// Builds each job order table of the page and, on the admin page, the filters
// of its one table. Tables already built are left as they are, with the
// filters they were given.
onEveryPageLoad(() => {
  const [dt] = [...document.querySelectorAll(".table:not(.notDataTable)")]
    .map((table) =>
      pageTable(table, {
        order: defaultOrder(table),
        pageLength: 25,
      }),
    )
    .filter(Boolean);
  if (!dt) return;
  removeDateFilter();

  if (window.location.pathname !== "/job_orders/admin") return; // only filter on admin page

  DataTable.ext.search.push(submittedWithinComputedDays);

  const dateRangeSelect = document.getElementById("date_range");
  const jobTypeCheckboxes = document.querySelectorAll(
    "input[name='job_type_filter[]']",
  );
  const jobStatusCheckboxes = document.querySelectorAll(
    "input[name='job_status_filter[]']",
  );
  const assignedToCheckboxes = document.querySelectorAll(
    "input[name='assigned_to_filter[]']",
  );
  const activeFiltersContainer = document.getElementById("active-filters");
  const filterTags = document.getElementById("filter-tags");
  const clearFiltersBtn = document.getElementById("clear-filters");

  dateRangeSelect.addEventListener("change", (e) => {
    handleDateRangeChange(e.target);
    applyFilters();
  });
  jobTypeCheckboxes.forEach((cb) =>
    cb.addEventListener("change", applyFilters),
  );
  jobStatusCheckboxes.forEach((cb) =>
    cb.addEventListener("change", applyFilters),
  );
  assignedToCheckboxes.forEach((cb) =>
    cb.addEventListener("change", applyFilters),
  );
  clearFiltersBtn.addEventListener("click", () => {
    const defaultDateRadio = document.getElementById("default_date");
    defaultDateRadio.checked = true;
    handleDateRangeChange(defaultDateRadio);

    jobTypeCheckboxes.forEach((cb) => (cb.checked = false));
    jobStatusCheckboxes.forEach((cb) => (cb.checked = false));
    assignedToCheckboxes.forEach((cb) => (cb.checked = false));
    applyFilters();
  });

  function getSelectedValues(checkboxes) {
    return Array.from(checkboxes)
      .filter((cb) => cb.checked)
      .map((cb) => cb.value);
  }

  function buildRegexSearch(values) {
    if (values.length === 0) return "";
    return values.map((v) => v).join("|");
  }

  function applyFilters() {
    const selectedTypes = getSelectedValues(jobTypeCheckboxes);
    const selectedStatuses = getSelectedValues(jobStatusCheckboxes);
    const selectedAssignedTo = getSelectedValues(assignedToCheckboxes);

    const typeRegex = buildRegexSearch(selectedTypes);
    const statusRegex = buildRegexSearch(selectedStatuses);
    const assignedToRegex = buildRegexSearch(selectedAssignedTo);

    dt.column(5).search(typeRegex, true, false); // job_type
    // no clue why the regex isn't matching the full string... it's working for everything else but here is a hack to make it work for now (and forever)
    dt.column(6).search(
      statusRegex.replace(/\(Waiting for Payment\)/g, "").trim(),
      true,
      false,
    ); // job_status
    dt.column(7).search(assignedToRegex, false, false); // assigned_to

    dt.draw();

    updateFilterDisplay(selectedTypes, selectedStatuses, selectedAssignedTo);
  }

  function updateFilterDisplay(types, statuses, assignedTos) {
    const selectedRadio = document.querySelector(
      'input[name="date_range"]:checked',
    );
    const labelText = selectedRadio
      ? selectedRadio.parentElement.textContent.trim()
      : null;

    const hasFilters =
      labelText !== "All time" ||
      types.length > 0 ||
      statuses.length > 0 ||
      assignedTos.length > 0;

    if (hasFilters) {
      activeFiltersContainer.classList.remove("d-none");
      filterTags.innerHTML = "";

      [labelText, ...types, ...statuses, ...assignedTos].forEach((value) => {
        if (value == "All time") return;
        if (value == "Assign") value = "Unassigned"; // Special case for "Assign"

        const badge = document.createElement("span");
        badge.className = "badge bg-secondary me-1";
        badge.textContent = value;
        filterTags.appendChild(badge);
      });
    } else {
      activeFiltersContainer.classList.add("d-none");
      filterTags.innerHTML = "";
    }
  }
});
