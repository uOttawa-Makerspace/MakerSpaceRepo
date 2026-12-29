import { Tooltip } from "bootstrap";
import type TomSelect from "tom-select";
import { oncePerElement, onEveryPageLoad } from "../src/on_page.js";
import { pageTable } from "../src/page_table.js";
import DataTable from "datatables.net-bs5";
import "datatables.net-select-bs5";
import { csrfHeaders } from "../src/csrf";
import { reportFailure, requestJson } from "../src/request_error";

type PickerSelect = HTMLSelectElement & TomSelect["input"];
type InlineField = HTMLInputElement | HTMLSelectElement;

// Handle grabbing the product gid on link paste. Text without a product number
// empties the field, so Save never stores a number from an earlier link.
export function handleLinkInput(this: HTMLInputElement) {
  const id = this.value.match(/\/products\/(\d+)/i)?.[1];

  const valueInput = document.querySelector<HTMLInputElement>("#value");
  if (valueInput) {
    valueInput.value = id ?? "";
  }
}

// Goes through a Set of numbers and returns the start and end of any continuous ranges in it
export const findContiguous = (set: Iterable<string | number>) => {
  const sorted = [...set].map(Number).sort((a, b) => a - b);
  if (sorted.length === 0) return [];
  const groups: [number, number][] = [];
  let start = sorted[0],
    prev = sorted[0];

  for (const n of sorted.slice(1)) {
    if (n !== prev + 1) {
      groups.push([start, prev]);
      start = n;
    }
    prev = n;
  }
  groups.push([start, prev]);
  return groups;
};

export function validateRange() {
  const modal = document.querySelector<HTMLElement>("#newRangeLockerModal");
  if (!modal) return;

  const createSet = requestedRange(modal);
  if (!createSet) return;

  const existing = existingSpecifiers(modal);
  showLockerRanges(
    modal.querySelector<HTMLElement>("#newRangeLockersAlreadyPresent"),
    [...existing.intersection(createSet)],
  );
  showLockerRanges(
    modal.querySelector<HTMLElement>("#newRangeLockersPossible"),
    [...createSet.difference(existing)],
  );
}

// A whole number as the server's Integer(text, 10) reads one: spaces around it,
// an optional sign, an optional 0d prefix and digits, which single underscores
// may group. Anything else, such as "1abc" or "1.5", is NaN.
const WHOLE_NUMBER = /^\s*([+-]?)(?:0d)?(\d+(?:_\d+)*)\s*$/i;

function wholeNumber(text: string) {
  const match = WHOLE_NUMBER.exec(text);
  return match ? Number(match[1] + match[2].replaceAll("_", "")) : NaN;
}

// The whole number in the modal's field, or NaN when the field is missing.
function fieldNumber(modal: Element, selector: string) {
  return wholeNumber(
    modal.querySelector<HTMLInputElement>(selector)?.value ?? "",
  );
}

// The specifiers from the start field to the end field, or null while either
// is missing or not a whole number, or the start is above the end.
function requestedRange(modal: Element) {
  const rangeStart = fieldNumber(modal, "#newLockerRangeStart");
  const rangeEnd = fieldNumber(modal, "#newLockerRangeEnd");

  if (isNaN(rangeStart) || isNaN(rangeEnd) || rangeStart > rangeEnd)
    return null;

  return new Set(
    Array.from({ length: rangeEnd - rangeStart + 1 }, (_, i) =>
      (rangeStart + i).toString(),
    ),
  );
}

// The specifiers of every existing locker, which the page renders on the
// modal. They are compared as text, as the server does: a range makes the
// lockers "1", "2", ..., so a locker named "01" or "A1" is not one of them.
function existingSpecifiers(modal: HTMLElement): Set<string> {
  return new Set(JSON.parse(modal.dataset.lockerSpecifiers || "[]"));
}

// Lists the specifiers as collapsed ranges in the list, or empties and hides
// the list when there are none.
function showLockerRanges(list: HTMLElement | null, specifiers: string[]) {
  if (!list) return;

  list
    .querySelector("ul")!
    .replaceChildren(...findContiguous(specifiers).map(rangeItem));
  list.hidden = specifiers.length === 0;
}

function rangeItem([first, last]: [number, number]) {
  const li = document.createElement("li");
  li.textContent =
    first === last
      ? (first as unknown as string)
      : `Range from ${first} to ${last}`;
  return li;
}

// Show a list of what's going to happen server-side when creating a range of lockers
const bindRangeInput = oncePerElement((input: HTMLInputElement) =>
  input.addEventListener("input", validateRange),
);

onEveryPageLoad(() => {
  const newRangeLockerModal = document.querySelector("#newRangeLockerModal");
  if (!newRangeLockerModal) return;
  bindRangeInput(
    newRangeLockerModal.querySelector<HTMLInputElement>("#newLockerRangeStart"),
  );
  bindRangeInput(
    newRangeLockerModal.querySelector<HTMLInputElement>("#newLockerRangeEnd"),
  );
});

const bindLinkInput = oncePerElement((input: HTMLInputElement) =>
  input.addEventListener("input", handleLinkInput),
);

onEveryPageLoad(() => {
  bindLinkInput(
    document.querySelector<HTMLInputElement>("#shopifyProductLink"),
  );
});

// Inline table editing (Size, Type, and Notes)
const inlineEditToggle = () =>
  document.querySelector<HTMLInputElement>("#lockerEditToggle");

// 1. AJAX handler for locker size/variant dropdown
function saveLockerSize(this: PickerSelect) {
  this.tomselect?.disable();

  const cell = this.closest("td");
  const spinner = cell?.querySelector<HTMLElement>(".spinner-border");
  const checkmark = cell?.querySelector<HTMLElement>(".fa-check, i");
  if (spinner) spinner.hidden = false;

  saveField(this, `/lockers/${this.dataset.lockerSizeFor}`)
    .then(() => flashShown(checkmark, 1500))
    .catch((error) => showSaveFailure(this, error))
    .finally(() => {
      if (spinner) spinner.hidden = true;
      if (inlineEditToggle()?.checked) this.tomselect?.enable();
    });
}

// 2. AJAX handler for Type (Audience) dropdown and Notes text field (handles both lockers and locker_rentals)
function saveInlineEdit(this: InlineField) {
  const lockerId = this.dataset.lockerId;
  const rentalId = this.dataset.rentalId;

  // Direct to locker_rentals if editing an assigned rental's staff notes, else to lockers
  const url = rentalId ? `/locker_rentals/${rentalId}` : `/lockers/${lockerId}`;

  saveField(this, url)
    .then(() => {
      flashClass(this, "is-valid", 1500);
      refreshSearchText(this);
      refreshTooltip(this);
    })
    .catch((error) => showSaveFailure(this, error));
}

// Sends the field's name and value to the url as a PATCH.
function saveField(field: InlineField, url: string) {
  const body = new FormData();
  body.append(field.name, field.value);
  return requestJson(url, {
    method: "PATCH",
    headers: csrfHeaders({ Accept: "application/json" }),
    body,
  });
}

// Tells the user why the save failed and marks the field invalid for a while.
function showSaveFailure(field: Element, error: unknown) {
  reportFailure(error);
  flashClass(field, "is-invalid", 3000);
}

function flashClass(element: Element, className: string, milliseconds: number) {
  element.classList.add(className);
  setTimeout(() => element.classList.remove(className), milliseconds);
}

function flashShown(
  element: HTMLElement | null | undefined,
  milliseconds: number,
) {
  if (!element) return;
  element.hidden = false;
  setTimeout(() => (element.hidden = true), milliseconds);
}

// Update the cell's data-search attribute so table searching works with the new text immediately
function refreshSearchText(input: InlineField) {
  const td = input.closest("td");
  if (!td) return;
  td.setAttribute("data-search", input.value);
  const table = document.querySelector("#locker_inventory_table");
  if (table && DataTable.isDataTable(table)) {
    new DataTable(table).cell(td).invalidate();
  }
}

function refreshTooltip(input: InlineField) {
  const tooltipWrapper = input.closest('[data-bs-toggle="tooltip"]');
  if (!tooltipWrapper) return;
  // dispose puts the old text back as the title, so set the new text after it
  Tooltip.getInstance(tooltipWrapper)?.dispose();
  tooltipWrapper.setAttribute("title", input.value || "No note");
  new Tooltip(tooltipWrapper);
}

// 3. Toggle switch to enable/disable all inline fields at once
function setInlineEditing(enabled: boolean) {
  // Toggle Size Dropdowns (TomSelect)
  document
    .querySelectorAll<PickerSelect>("[data-locker-size-for]")
    .forEach((el) => {
      if (el.tomselect) {
        enabled ? el.tomselect.enable() : el.tomselect.disable();
      } else {
        el.disabled = !enabled;
      }
    });

  // Toggle Type dropdowns and Notes text inputs
  document
    .querySelectorAll<InlineField>(".locker-inline-edit")
    .forEach((el) => (el.disabled = !enabled));
}

const bindSizeSelect = oncePerElement((select: PickerSelect) =>
  select.addEventListener("change", saveLockerSize),
);
const bindInlineEdit = oncePerElement((input: InlineField) =>
  input.addEventListener("change", saveInlineEdit),
);
const bindEditToggle = oncePerElement((toggle: HTMLInputElement) =>
  toggle.addEventListener("change", () => setInlineEditing(toggle.checked)),
);

onEveryPageLoad(() => {
  document
    .querySelectorAll<PickerSelect>("[data-locker-size-for]")
    .forEach(bindSizeSelect);
  document
    .querySelectorAll<InlineField>(".locker-inline-edit")
    .forEach(bindInlineEdit);

  const lockerEditToggle = inlineEditToggle();
  if (lockerEditToggle) {
    // Set initial state based on toggle switch
    setInlineEditing(lockerEditToggle.checked);
    bindEditToggle(lockerEditToggle);
  }
});

// The inventory table, with a select column, built when the page is loaded
// and on every later Turbo load (see pageTable).
onEveryPageLoad(() => {
  const table = document.querySelector(
    "#locker_inventory_table",
  ) as HTMLTableElement;
  if (!table) return;
  pageTable(table, {
    language: {
      search: "_INPUT_",
      searchPlaceholder: table.dataset.searchPlaceholder,
    },
    columnDefs: [
      {
        orderable: false,
        render: DataTable.render.select(),
        targets: 0,
      },
    ],
    select: {
      style: "os",
      selector: "td:first-child",
    },
    order: [[1, "asc"]],
  });
});

// The bulk edit dialog lists the lockers selected in the inventory table
function listSelectedLockers(table: Element, list: Element) {
  list.replaceChildren();
  const dt = new DataTable(table);
  dt.rows({ selected: true })
    .nodes()
    .each((el: HTMLTableRowElement) => {
      const li = document.createElement("li");
      li.textContent = el.cells[1].innerText;
      list.appendChild(li);

      const field = document.createElement("input");
      field.type = "hidden";
      field.name = "id[]";
      field.value = el.dataset.lockerId!;
      list.appendChild(field);
    });
}

const bindBulkEditModal = oncePerElement((modal: Element) =>
  modal.addEventListener("show.bs.modal", () =>
    listSelectedLockers(
      document.querySelector("#locker_inventory_table")!,
      document.querySelector("#lockerBulkEditList")!,
    ),
  ),
);

onEveryPageLoad(() => {
  const locker_inventory_table = document.querySelector(
    "#locker_inventory_table",
  );
  const lockerBulkEditList = document.querySelector("#lockerBulkEditList");
  const lockerBulkEditModal = document.querySelector<HTMLElement>(
    "#lockerBulkEditModal",
  );

  lockerBulkEditList?.replaceChildren();

  if (lockerBulkEditModal && locker_inventory_table) {
    bindBulkEditModal(lockerBulkEditModal);
  }
});
