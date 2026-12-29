import DataTable from "datatables.net-bs5";
import type { Api, InternalSettings } from "datatables.net-bs5";
import { onEveryPageLoad } from "../src/on_page.js";
import { pageTable } from "../src/page_table.js";

// Hides rows submitted more than the computed number of days ago. Registered
// once per admin page visit; it reads the current value on every redraw.
function submittedWithinComputedDays(
  settings: InternalSettings,
  _data: unknown,
  dataIndex: number,
) {
  const daysField = document.getElementById(
    "computed_days",
  ) as HTMLInputElement | null;
  if (!daysField) return true;

  // The submitted cell is localised text; its data-sort attribute holds the
  // machine-readable timestamp. Keep rows whose timestamp cannot be read.
  const cell = new DataTable.Api(settings).cell(dataIndex, 4).node();
  const date = new Date(cell?.dataset.sort as string);
  if (Number.isNaN(date.getTime())) return true;

  const diffDays = Math.floor(
    ((new Date() as unknown as number) - (date as unknown as number)) /
      (1000 * 60 * 60 * 24),
  );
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
export function defaultOrder(table: Element): [number, "asc" | "desc"][] {
  const headers = [...table.querySelectorAll<HTMLElement>("thead th")];
  const index = headers.findIndex((th) => th.dataset.sortDefault);
  if (index === -1) return [[3, "desc"]];
  return [[index, headers[index].dataset.sortDefault as "asc" | "desc"]];
}

// The admin page's checkbox filters, in the order their tags are shown: the
// column each searches, whether as a regular expression, and how the joined
// values become the search term.
interface CheckboxFilter {
  name: string;
  column: number;
  regex: boolean;
  term?: (values: string) => string;
}

const CHECKBOX_FILTERS: CheckboxFilter[] = [
  { name: "job_type_filter", column: 5, regex: true },
  {
    name: "job_status_filter",
    column: 6,
    regex: true,
    // The column shows a status waiting for payment without its suffix.
    term: (values: string) =>
      values.replace(/\(Waiting for Payment\)/g, "").trim(),
  },
  { name: "assigned_to_filter", column: 7, regex: false },
];

const SEMESTER_START_MONTHS = [8, 4, 0]; // September, May, January: latest first, find() relies on it

// Days since the start of the current semester: January 1, May 1 or September 1.
function daysSinceMostRecentSemesterStart() {
  const today = new Date();
  const startMonth = SEMESTER_START_MONTHS.find(
    (month) => month <= today.getMonth(),
  );
  const start = new Date(today.getFullYear(), startMonth!, 1);
  return Math.floor(
    ((today as unknown as number) - (start as unknown as number)) /
      (1000 * 60 * 60 * 24),
  );
}

function computedDaysFor(range: string) {
  if (range === "all") return "1000000"; // good enough :-)
  if (range === "semester") return daysSinceMostRecentSemesterStart();
  return range;
}

function setComputedDays(radio: HTMLInputElement) {
  (document.getElementById("computed_days") as HTMLInputElement).value =
    computedDaysFor(radio.value) as string;
}

function selectedDateRangeLabel() {
  const selectedRadio = document.querySelector(
    'input[name="date_range"]:checked',
  );
  return selectedRadio
    ? selectedRadio.parentElement!.textContent!.trim()
    : null;
}

function filterTag(value: string | null) {
  const badge = document.createElement("span");
  badge.className = "badge bg-secondary me-1";
  badge.textContent = value === "Assign" ? "Unassigned" : value;
  return badge;
}

// Tags every active filter but the all time range, and hides the summary when
// nothing is filtered.
function updateFilterDisplay(
  activeFiltersContainer: HTMLElement,
  filterTags: HTMLElement,
  values: string[],
) {
  const labelText = selectedDateRangeLabel();
  const hasFilters = labelText !== "All time" || values.length > 0;

  activeFiltersContainer.classList.toggle("d-none", !hasFilters);
  filterTags.replaceChildren();
  if (!hasFilters) return;

  [labelText, ...values]
    .filter((value) => value !== "All time")
    .forEach((value) => filterTags.appendChild(filterTag(value)));
}

function checkedValues(checkboxes: NodeListOf<HTMLInputElement>) {
  return Array.from(checkboxes)
    .filter((cb) => cb.checked)
    .map((cb) => cb.value);
}

function setUpAdminFilters(dt: Api) {
  DataTable.ext.search.push(submittedWithinComputedDays);

  const filters = CHECKBOX_FILTERS.map((filter) => ({
    ...filter,
    checkboxes: document.querySelectorAll<HTMLInputElement>(
      `input[name='${filter.name}[]']`,
    ),
  }));
  const activeFiltersContainer = document.getElementById("active-filters")!;
  const filterTags = document.getElementById("filter-tags")!;

  function applyFilters() {
    const selected = filters.flatMap(
      ({ checkboxes, column, regex, term = (t) => t }) => {
        const values = checkedValues(checkboxes);
        dt.column(column).search(term(values.join("|")), regex, false);
        return values;
      },
    );
    dt.draw();
    updateFilterDisplay(activeFiltersContainer, filterTags, selected);
  }

  document.getElementById("date_range")!.addEventListener("change", (e) => {
    setComputedDays(e.target as HTMLInputElement);
    applyFilters();
  });
  filters.forEach(({ checkboxes }) =>
    checkboxes.forEach((cb) => cb.addEventListener("change", applyFilters)),
  );
  document.getElementById("clear-filters")!.addEventListener("click", () => {
    const defaultDateRadio = document.getElementById(
      "default_date",
    ) as HTMLInputElement;
    defaultDateRadio.checked = true;
    setComputedDays(defaultDateRadio);
    filters.forEach(({ checkboxes }) =>
      checkboxes.forEach((cb) => (cb.checked = false)),
    );
    applyFilters();
  });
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

  setUpAdminFilters(dt);
});
