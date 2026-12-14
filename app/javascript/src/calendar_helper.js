import { RRule } from "rrule";
import { Modal } from "bootstrap";

import {
  dateValue,
  fieldValue,
  instantFromCalendar,
  storedRule,
  wallEnd,
  wallFromCalendar,
} from "./recurrence";

const DAY_MS = 24 * 60 * 60 * 1000;

// The dialog's time fields as they stand; saving compares them with how they
// were filled, so "update all" keeps the series' own times unless they changed.
export function timesShown() {
  const start = document.getElementById("start_time_field").value;
  const end = document.getElementById("end_time_field").value;
  const allDay = document.getElementById("all_day_checkbox").checked;
  return [start, end, allDay].join("|");
}

const byId = (id) => document.getElementById(id);
const eventForm = () => document.querySelector("#eventModal form");

// -------------------
// Reset modal to clean state
// -------------------
function resetModalState() {
  const form = eventForm();
  delete byId("keep_series_times").dataset.filled;

  // Save button back in its own container, labelled for a new draft
  positionSaveButton(false, false);

  // Back to the form for a new event: no PATCH/DELETE method, the create address
  form.querySelector('input[name="_method"]')?.remove();
  form.action = "/admin/events";

  // Event type unlocked, and its unavailability marks removed
  const eventTypeSelect = byId("event_type_select");
  eventTypeSelect.disabled = false;
  eventTypeSelect.value = "";
  eventTypeSelect.parentElement.querySelector(".lock-indicator")?.remove();
  form
    .querySelector('input[name="staff_unavailability[event_type]"]')
    ?.remove();

  byId("staff_select").innerHTML = "";
  [
    "recurrence_frequency",
    "recurrence_rule_field",
    "recurrence_until",
    "title",
    "description",
  ].forEach((id) => (byId(id).value = ""));
  document.querySelectorAll(".dayCheckbox").forEach((cb) => {
    cb.checked = false;
  });
  byId("all_day_checkbox").checked = false;
  byId("end_time_field").disabled = false;
  byId("update_this").checked = true;

  // Repeat options, training fields and the publish/delete footer hidden
  [
    "recurrence_options",
    "weekly_options",
    "training-fields",
    "publish_and_delete_forms",
    "publish_form",
    "unpublish_form",
    "delete_following_form",
    "delete_all_form",
  ].forEach((id) => (byId(id).style.display = "none"));

  byId("eventModalLabel").textContent = "Add Event";

  // Field names for an event, the staff select multiple
  setFormScope("event");
}

// -------------------
// Helper to switch input names between "event[name]" and "staff_unavailability[name]"
// -------------------
function setFormScope(scope) {
  const form = document.querySelector("#eventModal form");

  // Define field mappings
  const fieldMappings = {
    start_time_field: "utc_start_time",
    end_time_field: "utc_end_time",
    recurrence_rule_field: "recurrence_rule",
    title: "title",
    description: "description",
    utc_start_time: "utc_start_time",
    utc_end_time: "utc_end_time",
  };

  // Update specific fields
  Object.entries(fieldMappings).forEach(([fieldId, paramName]) => {
    document.getElementById(fieldId).name = `${scope}[${paramName}]`;
  });

  // Handle staff select specifically
  const staffSelect = document.getElementById("staff_select");
  if (scope === "staff_unavailability") {
    staffSelect.name = "staff_unavailability[user_id]";
    staffSelect.removeAttribute("multiple");
  } else {
    staffSelect.name = "staff_select[]";
    staffSelect.setAttribute("multiple", "multiple");
  }

  // Handle space_id
  form.querySelector('input[id$="space_id"], input[name$="[space_id]"]').name =
    `${scope}[space_id]`;
}

// -------------------
// Helper to toggle between Event Mode and Unavailability Mode
// -------------------
function toggleFormMode(type) {
  const form = document.querySelector("#eventModal form");
  const trainingFields = document.getElementById("training-fields");

  // Reset visibility
  trainingFields.style.display = "none";

  if (type === "unavailability") {
    // UNAVAILABILITY MODE
    const methodInput = form?.querySelector('input[name="_method"]');
    if (!form.action.includes("/unavailabilities") && !methodInput) {
      form.action = "/staff/unavailabilities";
    }

    // Change Input Scoping
    setFormScope("staff_unavailability");
  } else {
    // EVENT MODE
    const methodInput = form?.querySelector('input[name="_method"]');
    if (!form.action.includes("/events/") && !methodInput) {
      form.action = "/admin/events";
    }

    // Change Input Scoping
    setFormScope("event");

    if (type === "training") {
      trainingFields.style.display = "block";
    }
  }
}

// -------------------
// Lock the event type of an unavailability: the select disabled, the type sent
// in a hidden field instead, and a note saying why
// -------------------
function lockEventType() {
  const eventTypeSelect = byId("event_type_select");
  eventTypeSelect.value = "unavailability";
  eventTypeSelect.disabled = true;

  const hiddenTypeInput = document.createElement("input");
  hiddenTypeInput.type = "hidden";
  hiddenTypeInput.name = "staff_unavailability[event_type]";
  hiddenTypeInput.id = "event_type_hidden";
  hiddenTypeInput.value = "unavailability";
  eventForm().appendChild(hiddenTypeInput);

  const lockIndicator = document.createElement("small");
  lockIndicator.className = "lock-indicator text-muted d-block mt-1";
  lockIndicator.textContent = "🔒 Unavailability type cannot be changed";
  eventTypeSelect.parentElement.appendChild(lockIndicator);
}

// The event type select replaced by a copy without the listeners of an
// earlier opening, showing `type` and switching the form when it changes.
function listenToEventType(type) {
  const eventTypeSelect = byId("event_type_select");
  const newSelect = eventTypeSelect.cloneNode(true);
  eventTypeSelect.replaceWith(newSelect);
  newSelect.value = type;
  newSelect.addEventListener("change", (e) => {
    toggleFormMode(e.target.value);
  });
}

// -------------------
// Position save button correctly based on recurrence
// -------------------
export function positionSaveButton(hasRecurrence, isEditing) {
  const saveButton = document.getElementById("save_button");
  const saveButtonContainer = document.getElementById("save_button_container");
  const dropdownSaveContainer = document.getElementById(
    "dropdown_save_button_container",
  );
  const updateDropdown = document.getElementById("update_dropdown");

  if (!saveButton) return;

  // Recurring event edits save from the dropdown; everything else from the main container
  const inDropdown = hasRecurrence && isEditing;
  moveInto(
    inDropdown ? dropdownSaveContainer : saveButtonContainer,
    saveButton,
  );
  if (updateDropdown)
    updateDropdown.style.display = inDropdown ? "block" : "none";
  saveButton.value = isEditing ? "Update" : "Save Draft";
}

function moveInto(container, element) {
  if (container && !container.contains(element)) container.appendChild(element);
}

// -------------------
// Full Calendar Event Helpers
// -------------------
export function addEventClick() {
  // Reset everything first
  resetModalState();

  listenToEventType("");

  // Default state
  toggleFormMode("shift");
}

// manage_calendar_events.js marks the modal ready once its handlers are
// attached; until then (or after a failed load) no entry point may open it.
export function eventModalReady() {
  return document.getElementById("eventModal")?.dataset.ready === "true";
}

export function eventClick(eventImpl) {
  if (!eventModalReady()) return;
  openEventForEditing(eventImpl);
}

// The title to edit: the stored one when the feed sends it (an entry with no
// title sends null, which is an empty field), otherwise the calendar's label
// without its pencil mark.
function storedTitle(event) {
  if ("title" in event.extendedProps) return event.extendedProps.title ?? "";
  return event.title.replace(/✎/g, "").trim();
}

const WEEKDAYS = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"];

// The repeat of the clicked entry as the dialog shows it ({ frequency,
// weekdays, until }), or null for a single entry: what the feed sent
// (unavailabilities), or what the rule the calendar repeats an event by says
// (the rrule plugin's series definition).
function seriesOf(event) {
  if ("series" in event.extendedProps) return event.extendedProps.series;
  const options = event.recurringDef?.typeData.rruleSet._rrule[0].origOptions;
  return options ? seriesFromRule(options) : null;
}

function seriesFromRule(options) {
  const { freq, byweekday, until } = new RRule(options).options;
  return {
    frequency: RRule.FREQUENCIES[freq],
    weekdays: (byweekday || []).map((day) => WEEKDAYS[day]),
    until: until && dateValue(until.getTime()),
  };
}

// The repeat fields of a series, and the rule they make from the clicked
// occurrence's start (wall time), as it is stored.
function fillRepeatFields({ frequency, weekdays, until }, startWall) {
  const untilDate = until || "";
  const weekly = frequency === "WEEKLY";
  document.querySelector("#recurrence_rule_field").value = storedRule(
    { freq: RRule[frequency], byweekday: weekdays.map((day) => RRule[day]) },
    startWall,
    untilDate,
  );
  document.querySelector("#recurrence_options").style.display = "block";
  document.querySelector("#recurrence_frequency").value = frequency;
  document.querySelector("#weekly_options").style.display = weekly
    ? "block"
    : "none";
  weekdays.forEach((day) => {
    document.getElementById(`day_${day}`).checked = weekly;
  });
  document.querySelector("#recurrence_until").value = untilDate;
}

function openEventForEditing(eventImpl) {
  const event = eventImpl._def;
  const id = eventImpl.id.replace("event-", "");
  const isUnavailability = event.extendedProps.eventType === "unavailability";
  const [recordPath, scope] = isUnavailability
    ? [
        `/staff/unavailabilities/${event.extendedProps.recordId}`,
        "staff_unavailability",
      ]
    : [`/admin/events/${id}`, "event"];

  // Only edit events with an eventType
  if (!event.extendedProps.eventType) return;

  // Reset modal first
  resetModalState();

  const form = document.querySelector("#eventModal form");

  // SETUP FORM ACTION & METHOD
  form.action = recordPath;
  setFormScope(scope);

  // Add PATCH method
  const methodInput = document.createElement("input");
  methodInput.type = "hidden";
  methodInput.name = "_method";
  methodInput.value = "patch";
  form.appendChild(methodInput);

  // 2. SET MODAL TITLE
  document.getElementById("eventModalLabel").textContent = isUnavailability
    ? "Edit Unavailability"
    : "Edit Event";

  // 3. HANDLE EVENT TYPE DROPDOWN
  if (isUnavailability) lockEventType();
  else listenToEventType(event.extendedProps.eventType);

  // Trigger form mode
  toggleFormMode(event.extendedProps.eventType);

  // TIME FIELDS, in Toronto wall-clock time like the calendar
  const startTimeField = document.getElementById("start_time_field");
  const endTimeField = document.getElementById("end_time_field");
  const allDayCheckbox = document.getElementById("all_day_checkbox");

  const start = wallFromCalendar(eventImpl.startStr);
  allDayCheckbox.checked = eventImpl.allDay;
  endTimeField.disabled = eventImpl.allDay;
  startTimeField.value = fieldValue(start);
  endTimeField.value = fieldValue(
    eventImpl.allDay && !eventImpl.end
      ? start + DAY_MS
      : wallEnd(eventImpl.endStr, start),
  );
  document.getElementById("keep_series_times").dataset.filled = timesShown();

  // TITLE & DESCRIPTION
  document.getElementById("title").value = storedTitle(event);
  document.getElementById("description").value =
    event.extendedProps.description || "";

  // RECURRENCE
  const series = seriesOf(event);
  if (series) fillRepeatFields(series, start);

  // TRAINING FIELDS
  const trainingFields = document.getElementById("training-fields");
  if (event.extendedProps.eventType === "training") {
    trainingFields.style.display = "block";
    document.getElementById("training_select").value =
      event.extendedProps.trainingId || "";
    document.getElementById("language_select").value =
      event.extendedProps.language || "";
    document.getElementById("course_select").value =
      event.extendedProps.course_name?.id || "";
  }

  // STAFF SELECTION
  const staffSelect = document.getElementById("staff_select");
  staffSelect.innerHTML = "";

  const assignedUsers = isUnavailability
    ? [
        {
          id: event.extendedProps.userId,
          name: event.extendedProps.name?.split("(")[0]?.trim() || "User",
        },
      ]
    : event.extendedProps.assignedUsers || [];

  assignedUsers.forEach((staff) => {
    const option = document.createElement("option");
    option.value = staff.id;
    option.textContent = staff.name;
    option.selected = true;
    staffSelect.appendChild(option);
  });

  // Handle Single vs Multi select again to be safe
  if (isUnavailability) {
    staffSelect.removeAttribute("multiple");
    staffSelect.name = "staff_unavailability[user_id]";
  } else {
    staffSelect.setAttribute("multiple", "multiple");
    staffSelect.name = "staff_select[]";
  }

  // POSITION SAVE BUTTON
  const hasRecurrence = Boolean(series);
  positionSaveButton(hasRecurrence, true);

  // HANDLE PUBLISH BUTTON (events only)
  const publishForm = document.getElementById("publish_form");
  if (event.extendedProps.draft && !isUnavailability) {
    publishForm.action = `/admin/events/${id}/publish`;
    publishForm.style.display = "block";
  } else {
    publishForm.style.display = "none";
  }

  // HANDLE UNPUBLISH BUTTON (published events only)
  const unpublishForm = /** @type {HTMLFormElement} */ (
    document.getElementById("unpublish_form")
  );
  if (!event.extendedProps.draft && !isUnavailability) {
    unpublishForm.action = `/admin/events/${id}/publication`;
    unpublishForm.style.display = "block";
  } else {
    unpublishForm.style.display = "none";
  }

  // HANDLE DELETE BUTTONS
  document.getElementById("publish_and_delete_forms").style.display = "flex";

  const singleForm = document.getElementById("delete_single_form");
  const followingForm = document.getElementById("delete_following_form");
  const allForm = document.getElementById("delete_all_form");

  if (hasRecurrence) {
    followingForm.style.display = "block";
    allForm.style.display = "block";
  } else {
    followingForm.style.display = "none";
    allForm.style.display = "none";
  }

  // Set start_date for deletion: the instant of the clicked occurrence, as the
  // feed sent it (unavailabilities) or as the calendar draws it (events)
  const startDateValue =
    event.extendedProps.occurrenceStart ??
    new Date(instantFromCalendar(eventImpl.startStr)).toISOString();
  document.querySelectorAll(".delete_start_date").forEach((e) => {
    e.value = startDateValue;
  });

  // Set form actions
  singleForm.action =
    followingForm.action =
    allForm.action =
      `${recordPath}/delete_with_scope`;

  // SHOW MODAL
  const modal = new Modal(document.getElementById("eventModal"));
  modal.show();
}

export function eventCreate(info) {
  if (!eventModalReady()) {
    info.view.calendar.unselect(); // drop the highlight of the dragged range
    return;
  }

  document.getElementById("start_time_field").value = fieldValue(
    wallFromCalendar(info.startStr),
  );
  document.getElementById("end_time_field").value = fieldValue(
    wallFromCalendar(info.endStr),
  );

  // Click the add button then call addEventClick
  document.getElementById("addEventButton").click();
  addEventClick();
}
