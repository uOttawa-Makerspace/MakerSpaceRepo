import { Controller } from "@hotwired/stimulus";
import { Collapse, Modal } from "bootstrap";
import { RRule } from "rrule";

import { markWrong } from "../src/calendar_dialog.js";
import {
  newRepeatEndsBeforeStart,
  repeatShown,
  storedRule,
} from "../src/recurrence.js";
import {
  fieldValue,
  instantToWall,
  startOfDay,
  wallEnd,
  wallFromCalendar,
  wallOfField,
  wallToInstant,
} from "../src/wall_time.js";

const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;
const COLLECTION_PATH = "/staff/unavailabilities";

// The instant of the Toronto wall time in a datetime-local field.
function isoOfField(value) {
  return new Date(wallToInstant(wallOfField(value))).toISOString();
}

function showIf(element, shown, display = "block") {
  element.style.display = shown ? display : "none";
}

// Whether a delete form is offered for the entry: "readable-series" only for a
// repeat that can be read, "any-series" also for one that cannot.
function isOffered({ dataset }, { series, unreadableSeries }) {
  if (dataset.offeredFor === "readable-series") return Boolean(series);
  return Boolean(series || unreadableSeries);
}

// Stimulus defines the target accessors at runtime; this tells the type checker.
const TypedController = /** @type {new () => Controller<HTMLElement> & {
  exitMessageValue: string,
  allDayTarget: HTMLInputElement,
  startTimeTarget: HTMLInputElement,
  endTimeTarget: HTMLInputElement,
  timeErrorTarget: HTMLElement,
  frequencyTarget: HTMLSelectElement,
  optionsTarget: HTMLElement,
  untilTarget: HTMLInputElement,
  untilErrorTarget: HTMLElement,
  weeklyOptionsTarget: HTMLElement,
  dayCheckboxTargets: HTMLInputElement[],
  dayFreqErrorTarget: HTMLElement,
  utcStartTarget: HTMLInputElement,
  utcEndTarget: HTMLInputElement,
  ruleFieldTarget: HTMLInputElement,
  collapseTarget: HTMLElement,
  titleFieldTarget: HTMLInputElement,
  descriptionFieldTarget: HTMLTextAreaElement,
  labelTarget: HTMLElement,
  formTarget: HTMLFormElement,
  modalButtonsTarget: HTMLElement,
  saveButtonTarget: HTMLInputElement,
  updateDropdownTarget: HTMLElement,
  updateDropdownItemsTarget: HTMLElement,
  methodFieldTarget: HTMLInputElement,
  deleteChoicesTarget: HTMLElement,
  deleteFormTargets: HTMLFormElement[],
  occurrenceStartTargets: HTMLInputElement[],
  keepTimesTarget: HTMLInputElement,
  keepRepeatTarget: HTMLInputElement,
}} */ (/** @type {unknown} */ (Controller));

// The unavailability dialog (add and edit): opens in add, edit or range mode,
// validates the time range, handles all-day entries and repeat options, and
// sends the Toronto wall-clock times as instants with the stored recurrence
// rule when the form is submitted. It only reads and writes inside its own
// element.
export default class extends TypedController {
  static values = { exitMessage: String };

  static targets = [
    "allDay",
    "startTime",
    "endTime",
    "timeError",
    "frequency",
    "options",
    "until",
    "untilError",
    "weeklyOptions",
    "dayCheckbox",
    "dayFreqError",
    "utcStart",
    "utcEnd",
    "ruleField",
    "collapse",
    "titleField",
    "descriptionField",
    "label",
    "form",
    "modalButtons",
    "saveButton",
    "updateDropdown",
    "updateDropdownItems",
    "methodField",
    "deleteChoices",
    "deleteForm",
    "occurrenceStart",
    "keepTimes",
    "keepRepeat",
  ];

  // ---------------------------------------
  // Opening the dialog
  // ---------------------------------------
  // The element given as returnFocusTo gets the focus back when the dialog
  // closes (the button that opened it).
  openForAdd({ returnFocusTo = null } = {}) {
    this.returnFocusTo = returnFocusTo;
    this.filledTimes = null;
    this.filledRepeat = null;
    this.offerScope(false);
    this.formTarget.action = COLLECTION_PATH;
    this.methodFieldTarget.disabled = true;

    this.labelTarget.textContent = "Add Unavailability";
    this.saveButtonTarget.value = "Save";
    this.placeSaveButton(false);

    this.modal.show();
  }

  // A range dragged on the calendar: the start and end are the calendar's
  // strings, which already hold Toronto time.
  openForRange({ start, end }) {
    this.openForAdd();
    this.startTimeTarget.value = fieldValue(wallFromCalendar(start));
    this.endTimeTarget.value = fieldValue(wallFromCalendar(end));
  }

  // The entry is a plain object (see editableUnavailability): its record id,
  // title, description, all-day flag, the calendar's start and end strings,
  // the occurrence's start instant and, for a repeating entry, what the feed
  // sent of its repeat.
  openForEdit(entry) {
    const repeats = Boolean(entry.series);
    this.filledRepeat = null;

    this.modal.show();
    this.pointFormAt(entry.id);
    this.fillTimes(entry);
    this.filledTimes = this.timesShown();
    this.titleFieldTarget.value = entry.title;
    this.descriptionFieldTarget.value = entry.description;
    if (repeats) {
      this.restoreSeries(entry.series);
      this.filledRepeat = repeatShown(this.repeatFields);
    }

    this.labelTarget.textContent = "Edit Unavailability";
    this.saveButtonTarget.value = "Update";
    this.placeSaveButton(repeats);
    // an unreadable repeat keeps its choice, and so the answer about its rule
    this.offerScope(Boolean(entry.series || entry.unreadableSeries));
    this.showDeleteChoices(entry);
  }

  // The scope of a save is asked of a series alone: with the choices off, a
  // save posts none.
  offerScope(offered) {
    const radios = /** @type {NodeListOf<HTMLInputElement>} */ (
      this.element.querySelectorAll('input[name="update_scope"]')
    );
    radios.forEach((radio) => (radio.disabled = !offered));
  }

  get modal() {
    return Modal.getOrCreateInstance(this.element);
  }

  pointFormAt(id) {
    this.formTarget.action = `${COLLECTION_PATH}/${encodeURIComponent(id)}`;
    this.methodFieldTarget.disabled = false;
  }

  // The fields hold Toronto wall-clock times, like the calendar. An occurrence
  // whose wall-clock end is its start (one hour from the first 1:30 of the
  // night the clocks go back) has no end in the calendar; the form ends it one
  // wall-clock hour after its start.
  fillTimes(entry) {
    if (entry.allDay) {
      this.allDayTarget.checked = true;
      this.fillWholeDay(wallFromCalendar(entry.startStr));
    } else {
      const start = wallFromCalendar(entry.startStr);
      this.startTimeTarget.value = fieldValue(start);
      this.endTimeTarget.value = fieldValue(wallEnd(entry.endStr, start));
    }
  }

  // The repeat fields of a series as the feed sent it: its frequency, its
  // weekdays and the day it repeats until (the rule is built again on submit).
  restoreSeries({ frequency, weekdays, until }) {
    this.frequencyTarget.value = frequency;
    showIf(this.optionsTarget, true);
    showIf(this.weeklyOptionsTarget, this.weekly);
    this.dayCheckboxTargets.forEach((box) => {
      box.checked = this.weekly && weekdays.includes(box.value);
    });
    this.untilTarget.value = until || "";
  }

  // A repeating entry saves through the "update this / all" menu.
  placeSaveButton(repeats) {
    const place = repeats
      ? this.updateDropdownItemsTarget
      : this.modalButtonsTarget;
    place.appendChild(this.saveButtonTarget);
    showIf(this.updateDropdownTarget, repeats);
  }

  showDeleteChoices(entry) {
    const id = encodeURIComponent(entry.id);
    const path = `${COLLECTION_PATH}/${id}/delete_with_scope`;
    this.deleteFormTargets.forEach((form) => {
      form.action = path;
      // the form for one day is offered for every entry
      if (form.dataset.offeredFor) showIf(form, isOffered(form, entry));
    });
    showIf(this.deleteChoicesTarget, true, "flex");

    // The instant of the clicked occurrence, as the server sent it: the edit
    // form ("update this") and the delete forms post it
    this.occurrenceStartTargets.forEach((input) => {
      input.value = entry.occurrenceStart;
    });
  }

  // ---------------------------------------
  // Form events
  // ---------------------------------------
  // The form fields hold Toronto wall-clock times, like the calendar.
  validateSchedule() {
    const timesValid =
      wallOfField(this.startTimeTarget.value) <
      wallOfField(this.endTimeTarget.value);
    this.timeErrorTarget.classList.toggle("d-none", timesValid);
    const untilWrong = newRepeatEndsBeforeStart(
      this.repeatFields,
      wallOfField(this.startTimeTarget.value),
      this.filledRepeat,
    );
    markWrong(this.untilTarget, this.untilErrorTarget, untilWrong);
    this.enableSave(timesValid && !untilWrong);
  }

  // The repeat fields, as recurrence.js reads them.
  get repeatFields() {
    return {
      frequency: this.frequencyTarget,
      days: this.dayCheckboxTargets,
      until: this.untilTarget,
    };
  }

  enableSave(on) {
    this.saveButtonTarget.disabled = !on;
    this.saveButtonTarget.classList.toggle("disabled", !on);
  }

  startChanged() {
    if (this.allDayTarget.checked) this.snapToAllDay();
    this.validateSchedule();
  }

  snapToAllDay() {
    this.fillWholeDay(wallOfField(this.startTimeTarget.value));
    if (!this.weekly) return;
    this.tickOnly(this.startWeekday);
    this.dayFreqErrorTarget.classList.add("d-none");
  }

  // The whole Toronto day of a wall time, with the end locked.
  fillWholeDay(wallMs) {
    const startDate = startOfDay(wallMs);
    this.startTimeTarget.value = fieldValue(startDate);
    this.endTimeTarget.value = fieldValue(startDate + DAY_MS);
    this.endTimeTarget.disabled = true;
  }

  allDayChanged() {
    if (this.allDayTarget.checked) {
      this.snapToAllDay();
    } else {
      this.endTimeTarget.disabled = false;
      const start = wallToInstant(wallOfField(this.startTimeTarget.value));
      this.endTimeTarget.value = fieldValue(instantToWall(start + HOUR_MS));
    }
    this.validateSchedule();
  }

  frequencyChanged() {
    showIf(this.optionsTarget, this.frequencyTarget.value !== "");
    showIf(this.weeklyOptionsTarget, this.weekly);
    this.dayFreqErrorTarget.classList.add("d-none");
    // A weekly repeat starts on the weekday of the start
    this.tickOnly(this.weekly ? this.startWeekday : null);
    this.validateSchedule();
  }

  get weekly() {
    return this.frequencyTarget.value === "WEEKLY";
  }

  // The weekday of the start's Toronto wall time (0 is Sunday, like the boxes).
  get startWeekday() {
    return new Date(wallOfField(this.startTimeTarget.value)).getUTCDay();
  }

  // Ticks the box of that weekday only, or none.
  tickOnly(weekday) {
    this.dayCheckboxTargets.forEach((box, index) => {
      box.checked = index === weekday;
    });
  }

  // After the repeat's end or days changed: a weekly repeat needs a day.
  repeatChanged() {
    const none =
      this.weekly &&
      this.dayCheckboxTargets.every((checkbox) => !checkbox.checked);
    this.dayFreqErrorTarget.classList.toggle("d-none", !none);
    this.validateSchedule();
  }

  // A click inside the update menu must not close the dropdown.
  keepMenuOpen(event) {
    event.stopPropagation();
  }

  // ---------------------------------------
  // Modal events
  // ---------------------------------------
  confirmExit(event) {
    if (this.element.dataset.saved || confirm(this.exitMessageValue)) return;
    event.preventDefault();
    event.stopPropagation();
  }

  reset() {
    this.formTarget.reset();
    this.element.querySelector("#calendar_dialog_alert").replaceChildren();
    this.allDayTarget.checked = false;
    this.endTimeTarget.disabled = false;
    this.timeErrorTarget.classList.add("d-none");
    markWrong(this.untilTarget, this.untilErrorTarget, false);
    this.dayFreqErrorTarget.classList.add("d-none");
    this.enableSave(true);
    // close the recurrence options
    showIf(this.optionsTarget, false);
    showIf(this.weeklyOptionsTarget, false);
    new Collapse(this.collapseTarget, { toggle: false }).hide();
    // hide delete forms
    showIf(this.deleteChoicesTarget, false);
    this.returnFocusTo?.focus();
    this.returnFocusTo = null;
  }

  // Set values on modal open
  proposeTimes() {
    if (!this.startTimeTarget.value) {
      const now = wallOfField("");
      const nextHour = now - (now % HOUR_MS) + HOUR_MS;

      this.startTimeTarget.value = fieldValue(nextHour);
      this.endTimeTarget.value = fieldValue(nextHour + HOUR_MS);
    }

    this.validateSchedule();
  }

  // Before form submission, send the instants of the Toronto times
  sendInstants() {
    this.buildRule();
    // "update all" keeps the series' own times unless they were changed here:
    // the field ("1") is sent only while the times are as they were filled
    this.keepTimesTarget.disabled = this.timesShown() !== this.filledTimes;
    this.keepRepeatTarget.disabled =
      repeatShown(this.repeatFields) !== this.filledRepeat;

    this.utcStartTarget.value = isoOfField(this.startTimeTarget.value);
    this.utcEndTarget.value = isoOfField(this.endTimeTarget.value);
  }

  // The time fields as they stand.
  timesShown() {
    return [
      this.startTimeTarget.value,
      this.endTimeTarget.value,
      this.allDayTarget.checked,
    ].join("|");
  }

  // The rule as it is stored: the start in Toronto time, the end a UTC stamp.
  buildRule() {
    const frequency = this.frequencyTarget.value;
    const byweekday = this.dayCheckboxTargets
      .filter((cb) => cb.checked)
      .map((cb) => RRule[cb.value]);
    const start = wallOfField(this.startTimeTarget.value);
    const options = { freq: RRule[frequency], byweekday };
    this.ruleFieldTarget.value =
      frequency === ""
        ? ""
        : storedRule(options, start, this.untilTarget.value);
  }
}
