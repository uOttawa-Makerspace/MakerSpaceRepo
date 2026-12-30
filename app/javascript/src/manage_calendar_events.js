import { Collapse } from "bootstrap";
import { RRule } from "rrule";

import { markWrong, sendOnce } from "./calendar_dialog.js";
import { addEventClick, repeatFields, timesShown } from "./calendar_helper";
import { EventStaff } from "./event_staff";
import { onPageLoad } from "./on_page";
import {
  newRepeatEndsBeforeStart,
  repeatShown,
  storedRule,
  weeklyWithoutDay,
  yearWritten,
} from "./recurrence";
import {
  fieldValue,
  instantToWall,
  startOfDay,
  wallFromString,
  wallOfField,
  wallToInstant,
  DAY_MS,
  HOUR_MS,
} from "./wall_time";

function addEventButton() {
  return /** @type {HTMLButtonElement} */ (
    document.getElementById("addEventButton")
  );
}

// The button that opens the form, and that of the head of a phone.
function offerAdding(offered) {
  const heads = /** @type {NodeListOf<HTMLButtonElement>} */ (
    document.querySelectorAll("[data-calendar-phone-action]")
  );
  [addEventButton(), ...heads].forEach(
    (button) => (button.disabled = !offered),
  );
}

// "Not ready" is the state at every start, including a page Turbo restored
// from its cache: the modal is closed to every entry point until the
// handlers below are attached again.
function resetReadyState() {
  document.getElementById("eventModal").removeAttribute("data-ready");
  offerAdding(false);
  document.getElementById("staff_load_error").classList.add("d-none");
}

document.addEventListener("turbo:before-cache", () => {
  if (document.getElementById("eventModal")) resetReadyState();
});

onPageLoad("#eventModal", () => {
  resetReadyState();

  const container = document.querySelector("#content");

  // Recurrence rule
  const fields = repeatFields();
  const { frequency, days: dayCheckboxes, until: untilInput } = fields;
  const options = container.querySelector("#recurrence_options");
  const weeklyOptions = container.querySelector("#weekly_options");
  const ruleField = container.querySelector("#recurrence_rule_field");
  // Sent with a series, to keep its stored repeat while the fields are as filled
  const keepRepeat = /** @type {HTMLInputElement} */ (
    document.getElementById("keep_series_repeat")
  );

  // Time selection
  const allDayCheckbox = document.getElementById("all_day_checkbox");
  const startTimeField = /** @type {HTMLInputElement} */ (
    document.getElementById("start_time_field")
  );
  const endTimeField = document.getElementById("end_time_field");

  // Other stuffs
  const timeError = document.getElementById("time_error");
  const untilError = document.getElementById("until_error");
  const dayFreqError = document.getElementById("day_freq_error");
  const saveButton = document.getElementById("save_button");
  const radios = document.querySelectorAll("#update_dropdown_items *");

  const eventForm = document.getElementById("eventForm");
  // Where the server's refusal of a save is shown
  const refusal = document.querySelector("#eventModal #calendar_dialog_alert");
  // The staff field of the present opening, from "show" to "hidden" (which also
  // comes when the page is left with the dialog open)
  let staff = null;

  // Helper functions
  // The form fields hold Toronto wall-clock times, like the calendar.
  const endsAfterStart = () =>
    wallOfField(endTimeField.value) > wallOfField(startTimeField.value);

  function validateSchedule() {
    const timesValid = endsAfterStart();
    timeError.classList.toggle("d-none", timesValid);
    const untilWrong = newRepeatEndsBeforeStart(
      fields,
      wallOfField(startTimeField.value),
      keepRepeat.dataset.filled,
    );
    markWrong(untilInput, untilError, untilWrong);
    const valid = timesValid && !untilWrong;
    saveButton.disabled = !valid;
    saveButton.classList.toggle("disabled", !valid);
  }

  // The rule as it is stored: the start in Toronto time, the end a UTC stamp.
  function buildRule() {
    if (frequency.value === "") {
      ruleField.value = "";
      return;
    }

    ruleField.value = storedRule(
      {
        freq: RRule[frequency.value] || RRule.DAILY,
        byweekday: dayCheckboxes
          .filter((cb) => cb.checked)
          .map((cb) => RRule[cb.value]),
      },
      wallOfField(startTimeField.value),
      untilInput.value,
    );
  }

  function snapToAllDay() {
    const startDate = startOfDay(wallOfField(startTimeField.value));

    startTimeField.value = fieldValue(startDate);
    endTimeField.value = fieldValue(startDate + DAY_MS);
    endTimeField.disabled = true;

    if (frequency.value === "WEEKLY") {
      clearWeekdays();
      tickWeekday(startDate);
      dayFreqError.classList.add("d-none");
    }
  }

  const clearWeekdays = () =>
    dayCheckboxes.forEach((checkbox) => (checkbox.checked = false));
  // Ticks the box of the weekday of a wall time.
  const tickWeekday = (wallMs) =>
    (dayCheckboxes[new Date(wallMs).getUTCDay()].checked = true);

  // The UTC stamp of the instant of a Toronto wall time, as the server takes it.
  const instantStamp = (wallMs) =>
    new Date(wallToInstant(wallMs)).toISOString();
  const instantOfField = (field) => instantStamp(wallFromString(field.value));

  // Asks the server which staff are unavailable for the event in the form
  // (its occurrences over four weeks), in the space the form names. The admin
  // is told when there is no answer. An event that ends before it starts has
  // nothing to rank, nor has a repeat whose end is still being typed.
  function rankStaff() {
    if (!endsAfterStart() || !yearWritten(untilInput.value)) return;
    const space = /** @type {HTMLInputElement} */ (
      eventForm.querySelector('[name$="[space_id]"]')
    );
    const query = new URLSearchParams({
      space_id: space.value,
      start: instantOfField(startTimeField),
      end: instantOfField(endTimeField),
      recurrence_rule: ruleField.value,
    });
    const { classList } = document.getElementById("staff_load_error");
    staff.rank(query, (answered) => classList.toggle("d-none", answered));
  }

  // The times or the repeat changed: the rule follows, and other staff may be free.
  function scheduleChanged() {
    validateSchedule();
    buildRule();
    rankStaff();
  }

  function isTitleAutogenerated(title, allStaffNames) {
    if (allStaffNames.length === 0) return false;

    // Escape and sort names to avoid partial matches
    const escapedNames = allStaffNames
      .map((name) => name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))
      .sort((a, b) => b.length - a.length);

    const namesPattern = `(?:${escapedNames.join("|")})`;
    const nameGroupPattern = `${namesPattern}(?:, ${namesPattern})*`;

    const fullPattern = `\\sfor\\s${nameGroupPattern}$`;

    const regex = new RegExp(fullPattern);
    return regex.test(title);
  }

  // Event listeners
  allDayCheckbox.addEventListener("change", () => {
    if (allDayCheckbox.checked) {
      snapToAllDay();
    } else {
      endTimeField.disabled = false;
      const start = wallToInstant(wallOfField(startTimeField.value));
      endTimeField.value = fieldValue(instantToWall(start + HOUR_MS));
    }
    scheduleChanged();
  });

  // Auto-set end time when start time changes
  startTimeField.addEventListener("change", () => {
    if (allDayCheckbox.checked) {
      snapToAllDay();
    }
    scheduleChanged();
  });

  // Validate when end time changes manually
  endTimeField.addEventListener("change", scheduleChanged);

  // Manage when frequency changes
  frequency.addEventListener("change", () => {
    const freq = frequency.value;
    options.style.display = freq ? "block" : "none";
    weeklyOptions.style.display = freq === "WEEKLY" ? "block" : "none";
    dayFreqError.classList.add("d-none");

    // Only the start's weekday ticked for weekly, no day otherwise
    clearWeekdays();
    if (freq === "WEEKLY") tickWeekday(wallOfField(startTimeField.value));
    scheduleChanged();
  });

  // Manage when the until date or checkboxes change
  [untilInput, ...dayCheckboxes].forEach((el) => {
    el.addEventListener("change", () => {
      dayFreqError.classList.toggle("d-none", !weeklyWithoutDay(fields));
      scheduleChanged();
    });
  });

  untilInput.addEventListener("blur", validateSchedule);

  // "Update" radio buttons
  radios.forEach((radio) => {
    radio.addEventListener("click", (e) => {
      e.stopPropagation(); // Stop the dropdown from closing
    });
  });

  // Confirm before modal exit
  const modal = document.getElementById("eventModal");
  sendOnce(modal);
  // Heard on the dialog: each opening replaces the type select, and its own
  // listener (which switches the form) runs first.
  modal.addEventListener("change", (e) => {
    const { id } = /** @type {HTMLElement} */ (e.target);
    if (id === "event_type_select") staff?.followType();
  });
  modal.addEventListener("hide.bs.modal", (e) => {
    if (!modal.dataset.saved && !confirm(modal.dataset.exitMessage)) {
      e.preventDefault();
      e.stopPropagation();
      return;
    }
    // until "hidden": Bootstrap would open it again while the layer behind it
    // still fades
    modal.dataset.shown = "closing";
  });
  // Ready signal: set once the open transition has finished, since a modal
  // still fading in ignores a close request
  modal.addEventListener("shown.bs.modal", () => {
    modal.dataset.shown = "true";
  });
  // The opening is over: its staff field ends, and the form is left as for a
  // new event, which "+ Add Event" opens before it resets anything
  modal.addEventListener("hidden.bs.modal", () => {
    delete modal.dataset.shown;
    staff?.end();
    staff = null;
    modal.querySelector("form").reset();
    addEventClick();
    modal.querySelector("#calendar_dialog_alert").replaceChildren();
    timeError.classList.add("d-none");
    markWrong(untilInput, untilError, false);
    dayFreqError.classList.add("d-none");
    saveButton.disabled = false;
    saveButton.classList.remove("disabled");
    // close accordion
    new Collapse(document.querySelector("#accordion .collapse"), {
      toggle: false,
    }).hide();
  });
  // Set values on modal open
  modal.addEventListener("show.bs.modal", (e) => {
    if (modal.dataset.shown) {
      e.preventDefault();
      return;
    }
    // until "shown": nothing else may be opened in it
    modal.dataset.shown = "opening";
    if (!startTimeField.value) {
      const now = wallOfField("");
      const nextHour = now - (now % HOUR_MS) + HOUR_MS;

      startTimeField.value = fieldValue(nextHour);
      endTimeField.value = fieldValue(nextHour + HOUR_MS);
    }

    validateSchedule();
    staff = new EventStaff(document.getElementById("staff_select"));
    rankStaff();
  });

  // Before form submission, send the instants of the Toronto times
  eventForm.addEventListener("submit", () => {
    buildRule();
    const keepTimes = document.getElementById("keep_series_times");
    // sent ("1") only while the times are as the dialog filled them
    keepTimes.disabled = keepTimes.dataset.filled !== timesShown();
    keepRepeat.disabled = keepRepeat.dataset.filled !== repeatShown(fields);

    document.getElementById("utc_start_time").value = instantStamp(
      wallOfField(startTimeField.value),
    );
    document.getElementById("utc_end_time").value = instantStamp(
      wallOfField(endTimeField.value),
    );

    // Autogenerate title if not customized
    const title = document.getElementById("title");
    if (title.value.trim()) {
      if (isTitleAutogenerated(title.value, staff.names)) title.value = "";
    }
  });

  // Every modal handler above is attached: the page may now open the modal.
  modal.dataset.ready = "true";
  offerAdding(true);
});
