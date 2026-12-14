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
// Helper to toggle between Event Mode and Unavailability Mode: the field names,
// and the create address unless a record is being edited
// -------------------
// Opening a record also takes its address, dialog title, type select, staff
// and whether it can be published from its mode.
const FORM_MODES = {
  unavailability: {
    scope: "staff_unavailability",
    recordPath: "/unavailabilities",
    createPath: "/staff/unavailabilities",
    addressOf: (eventImpl) =>
      `/staff/unavailabilities/${eventImpl._def.extendedProps.recordId}`,
    editLabel: "Edit Unavailability",
    showType: () => lockEventType(),
    staffOf: (props) => [unavailableUser(props)],
    publishable: false,
  },
  event: {
    scope: "event",
    recordPath: "/events/",
    createPath: "/admin/events",
    addressOf: (eventImpl) =>
      `/admin/events/${eventImpl.id.replace("event-", "")}`,
    editLabel: "Edit Event",
    showType: (props) => listenToEventType(props.eventType),
    staffOf: (props) => props.assignedUsers,
    publishable: true,
  },
};

// Every type but unavailability is an event.
const formModeOf = (type) => FORM_MODES[type] ?? FORM_MODES.event;

function toggleFormMode(type) {
  const form = eventForm();
  const mode = formModeOf(type);
  const editing = form.querySelector('input[name="_method"]');
  if (!editing && !form.action.includes(mode.recordPath)) {
    form.action = mode.createPath;
  }
  setFormScope(mode.scope);
  byId("training-fields").style.display =
    type === "training" ? "block" : "none";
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
  const props = event.extendedProps;
  // Only edit events with an eventType
  if (!props.eventType) return;

  const mode = formModeOf(props.eventType);
  const recordPath = mode.addressOf(eventImpl);

  resetModalState();
  editRecordAt(recordPath);
  byId("eventModalLabel").textContent = mode.editLabel;
  mode.showType(props);
  toggleFormMode(props.eventType);

  const start = fillTimes(eventImpl);
  byId("title").value = storedTitle(event);
  byId("description").value = props.description || "";
  const series = seriesOf(event);
  if (series) fillRepeatFields(series, start);
  fillTraining(props);
  fillStaff(mode.staffOf(props));

  positionSaveButton(Boolean(series), true);
  showPublication(recordPath, props.draft, mode.publishable);
  showDeletion(recordPath, Boolean(series), deletionStart(eventImpl));

  new Modal(byId("eventModal")).show();
}

// The form sends a PATCH to the record.
function editRecordAt(recordPath) {
  const form = eventForm();
  form.action = recordPath;
  const methodInput = document.createElement("input");
  methodInput.type = "hidden";
  methodInput.name = "_method";
  methodInput.value = "patch";
  form.appendChild(methodInput);
}

// The time fields, in Toronto wall-clock time like the calendar, as the
// dialog filled them; returns the wall start.
function fillTimes(eventImpl) {
  const start = wallFromCalendar(eventImpl.startStr);
  const end =
    eventImpl.allDay && !eventImpl.end
      ? start + DAY_MS
      : wallEnd(eventImpl.endStr, start);
  byId("all_day_checkbox").checked = eventImpl.allDay;
  byId("end_time_field").disabled = eventImpl.allDay;
  byId("start_time_field").value = fieldValue(start);
  byId("end_time_field").value = fieldValue(end);
  byId("keep_series_times").dataset.filled = timesShown();
  return start;
}

function fillTraining(props) {
  if (props.eventType !== "training") return;
  byId("training_select").value = props.trainingId || "";
  byId("language_select").value = props.language || "";
  byId("course_select").value = props.course_name?.id || "";
}

// The owner of an unavailability, named without the note in brackets.
function unavailableUser(props) {
  return { id: props.userId, name: props.name?.split("(")[0].trim() || "User" };
}

function fillStaff(assignedUsers) {
  const staffSelect = byId("staff_select");
  staffSelect.innerHTML = "";
  (assignedUsers || []).forEach((staff) => {
    const option = document.createElement("option");
    option.value = staff.id;
    option.textContent = staff.name;
    option.selected = true;
    staffSelect.appendChild(option);
  });
}

// Publish for a draft event, unpublish for a published one, neither for an
// unavailability.
function showPublication(recordPath, draft, publishable) {
  showForm("publish_form", publishable && draft, `${recordPath}/publish`);
  showForm(
    "unpublish_form",
    publishable && !draft,
    `${recordPath}/publication`,
  );
}

function showForm(id, shown, action) {
  const form = byId(id);
  if (shown) form.action = action;
  form.style.display = shown ? "block" : "none";
}

// The start of the clicked occurrence for deletion: its instant as the feed
// sent it (unavailabilities) or as the calendar draws it (events).
function deletionStart(eventImpl) {
  return (
    eventImpl._def.extendedProps.occurrenceStart ??
    new Date(instantFromCalendar(eventImpl.startStr)).toISOString()
  );
}

// The delete choices: "this and following" and "all" only for a series.
function showDeletion(recordPath, repeats, startDate) {
  byId("publish_and_delete_forms").style.display = "flex";
  ["delete_following_form", "delete_all_form"].forEach((id) => {
    byId(id).style.display = repeats ? "block" : "none";
  });
  document.querySelectorAll(".delete_start_date").forEach((input) => {
    input.value = startDate;
  });
  ["delete_single_form", "delete_following_form", "delete_all_form"].forEach(
    (id) => (byId(id).action = `${recordPath}/delete_with_scope`),
  );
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
