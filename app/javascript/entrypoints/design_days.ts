import Sortable from "sortablejs";
import type { SortableEvent } from "sortablejs";

// Verify sheet ID
document.addEventListener("turbo:load", function () {
  let verifyDesignDaySheetButton = document.getElementById(
    "verifyDesignDaySheet",
  );

  let sheetKeyInput = document.getElementById(
    "design_day_sheet_key",
  ) as HTMLInputElement | null;
  let sheetInvalidWarning = document.getElementById("sheet_key_may_be_invalid");
  let sheetKeyPreviewUrl = document.getElementById(
    "sheet_key_preview_url",
  ) as HTMLAnchorElement | null;

  let sheetStatusVerified = document.getElementById("sheet_key_verified_icon");
  let sheetStatusMaybe = document.getElementById("sheet_key_maybe_icon");
  let sheetStatusError = document.getElementById("sheet_key_error_icon");

  function validationStatus(status: string) {
    sheetStatusVerified!.hidden = !(status == "verified");
    sheetStatusMaybe!.hidden = !(status == "maybe");
    sheetStatusError!.hidden = !(status == "error");
  }

  function sheetNotFound() {
    //console.log("Sheet not found");
    sheetInvalidWarning!.hidden = false;
    validationStatus("error");
  }

  function sheetFound(key: RegExpExecArray) {
    //console.log("Sheet found");
    // the field takes the match as its text
    sheetKeyInput!.value = key as unknown as string;
    sheetInvalidWarning!.hidden = true;
    validationStatus("verified");
  }

  function verifySheetId() {
    // Crude test to make sure the sheet exists
    // Assuming user copy/pastes a sheet directly into input field
    let find_id = /[^/]{44}/; // Key is 44 characters long
    let url_or_key = sheetKeyInput!.value;
    let key = find_id.exec(url_or_key.split("?")[0]); // remove any GET queries
    //console.log(`Potential key ${key}`);

    // Update url preview
    let urlStub = `https://docs.google.com/spreadsheets/d/${key || sheetKeyInput!.value}`;
    sheetKeyPreviewUrl!.href = urlStub;
    sheetKeyPreviewUrl!.textContent = urlStub;

    if (key) {
      sheetFound(key);
    } else {
      // passes the empty match, which sheetNotFound does not read
      (sheetNotFound as (key: null) => void)(key);
    }
  }

  if (verifyDesignDaySheetButton) {
    verifyDesignDaySheetButton.addEventListener("click", (event) => {
      event.preventDefault();
      verifySheetId();
    });
  }

  // Auto-verify on paste only
  if (sheetKeyInput) {
    sheetKeyInput.addEventListener("input", (event) => {
      validationStatus("maybe");
      // Field was changed
      if ((event as InputEvent).inputType == "insertFromPaste") {
        verifySheetId();
      }
    });
  }
});

function addTemplateField(event: Event) {
  // Prevent form submit
  event.preventDefault();

  // Get actual button with selector
  let btn = event.currentTarget as HTMLElement;

  // Find template and clone
  let templateSelector = btn.dataset.templateFields;
  let template = document.querySelector(templateSelector!);

  let newField = template!.cloneNode(true) as HTMLElement;
  // Remove template attributes
  newField.removeAttribute("id");
  newField.removeAttribute("disabled");
  newField.hidden = false;

  // Find all elements named with template and replace with a random name, to
  // prevent conflicts
  let newName = Date.now();

  // only replace TEMPLATE in specific attributes, never in innerHTML
  // only a field has a name, and only a label an htmlFor; replaceAll writes
  // the number as text
  type Named = HTMLElement & { name?: string; htmlFor?: string };
  newField.querySelectorAll<Named>("[name], [for], [id]").forEach((el) => {
    if (el.name) {
      el.name = el.name.replaceAll("TEMPLATE", newName as unknown as string);
    }
    if (el.id) {
      el.id = el.id.replaceAll("TEMPLATE", newName as unknown as string);
    }
    if (el.htmlFor) {
      el.htmlFor = el.htmlFor.replaceAll(
        "TEMPLATE",
        newName as unknown as string,
      );
    }
  });

  btn.insertAdjacentElement("beforebegin", newField);

  // Attach event listeners
  newField
    .querySelectorAll("[data-delete-template]")
    .forEach(attachRemoveTemplateField);

  // Redo ordering
  redoOrdering();
}

function attachRemoveTemplateField(target: Element) {
  target.addEventListener("change", function (event) {
    if ((event.currentTarget as HTMLInputElement).checked) {
      (event.currentTarget as Element).closest("fieldset")!.hidden = true;
    }
  });
}

// Add/delete fields
document.addEventListener("turbo:load", function () {
  document.querySelectorAll("[data-template-fields]").forEach((el) => {
    el.addEventListener("click", addTemplateField);
  });

  document.querySelectorAll("[data-delete-template]").forEach((el) => {
    attachRemoveTemplateField(el);
  });
});

function redoOrdering() {
  // Set orderings first, as displayed client-side
  // querySelectorAll guarantees document order
  document
    .querySelectorAll<HTMLInputElement>("input.ordering-attribute")
    // the field takes the number as its text
    .forEach((el, index) => (el.value = index as unknown as string));
}

// Sorting schedules manually
document.addEventListener("turbo:load", function () {
  document.querySelectorAll(".design-day-schedule-sort-list").forEach((el) => {
    new Sortable(el, {
      group: "design_day_schedule", // Same group for all
      handle: ".sort-handle",
      swapThreshold: 0.3,
      onSort: function (evt: SortableEvent) {
        let toEventForValue = evt.to.dataset.eventFor;
        // Update event_for of dragged schedule
        let eventForInput = evt.item.querySelector<HTMLInputElement>(
          "input.event-for-attribute",
        )!;
        eventForInput.value = toEventForValue as string;

        // Update ordering of dragged schedule
        let orderingInput = evt.item.querySelector<HTMLInputElement>(
          "input.ordering-attribute",
        )!;
        // orderingInput.value = evt.newIndex;
        redoOrdering();

        console.log(
          `Moving to ${toEventForValue}: new event_for: ${eventForInput.value}, new order: ${orderingInput.value}`,
        );
      },
    });
  });
  redoOrdering();
});

// Floorplan editing tools
document.addEventListener("turbo:load", function () {
  const floorplanContainer = document.querySelector(
    "[data-floorplan-container]",
  );
  const floorplanTemplate = document.querySelector("[data-floorplan-template]");

  // Design day is hardcoded to two days (1 and 2) for now.
  const selectedDayInput = document.querySelector<HTMLInputElement>(
    "[data-selected-day-input]",
  );
  let selectedDay = selectedDayInput?.value || "1";

  function showFloorplansForDay(day: string) {
    selectedDay = day;

    if (selectedDayInput) selectedDayInput.value = day;
    const url = new URL(window.location.href);
    url.searchParams.set("day", day);
    window.history.replaceState(window.history.state, "", url);

    document
      .querySelectorAll<HTMLElement>("[data-design-day-select]")
      .forEach((btn) => {
        const isSelected = btn.dataset.designDaySelect === day;
        btn.classList.toggle("btn-primary", isSelected);
        btn.classList.toggle("btn-outline-primary", !isSelected);
        btn.setAttribute("aria-pressed", String(isSelected));
      });

    let visibleCount = 0;
    document
      .querySelectorAll<HTMLElement>("[data-floorplan-day]")
      .forEach((row) => {
        const isVisible = row.dataset.floorplanDay === day;
        row.classList.toggle("d-none", !isVisible);
        if (isVisible) visibleCount++;
      });

    document
      .querySelectorAll<HTMLElement>("[data-day-section]")
      .forEach((section) => {
        section.classList.toggle("d-none", section.dataset.daySection !== day);
      });

    const emptyMessage = document.querySelector<HTMLElement>(
      "[data-floorplan-empty]",
    );
    if (emptyMessage) emptyMessage.hidden = visibleCount > 0;

    document
      .querySelectorAll("[data-selected-day-label]")
      .forEach((el) => (el.textContent = day));
  }

  function floorplanDelete(evt: Event) {
    evt.preventDefault();
    (evt.currentTarget as Element).parentElement!.remove();
    showFloorplansForDay(selectedDay);
  }

  function newFloorplanInput() {
    const clone = floorplanTemplate!.cloneNode(true) as HTMLElement;
    clone.dataset.floorplanDay = selectedDay;
    clone.querySelector<HTMLInputElement>("[data-floorplan-day-input]")!.value =
      selectedDay;
    clone
      .querySelector("[data-floorplan-delete]")!
      .addEventListener("click", floorplanDelete);
    return clone;
  }

  document
    .querySelectorAll<HTMLElement>("[data-design-day-select]")
    .forEach((btn) => {
      btn.addEventListener("click", (evt) => {
        evt.preventDefault();
        showFloorplansForDay(btn.dataset.designDaySelect!);
      });
    });

  document.querySelectorAll("[data-floorplan-delete]").forEach((el) => {
    el.addEventListener("click", floorplanDelete);
  });

  document
    .querySelector("[data-floorplan-add]")!
    .addEventListener("click", (evt) => {
      evt.preventDefault();
      floorplanContainer!.appendChild(newFloorplanInput());
      showFloorplansForDay(selectedDay);
    });

  showFloorplansForDay(selectedDay);
});
