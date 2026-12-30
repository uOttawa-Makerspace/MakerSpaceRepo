import { RRule } from "rrule";
import { Modal } from "bootstrap";

import { repeatShown, storedRule } from "./recurrence";
import {
  fieldValue,
  instantFromCalendar,
  wallEnd,
  wallFromCalendar,
} from "./wall_time";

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

// The repeat fields of the dialog, as recurrence.js reads them.
export const repeatFields = () => ({
  frequency: /** @type {HTMLSelectElement} */ (byId("recurrence_frequency")),
  days: /** @type {HTMLInputElement[]} */ ([
    ...document.querySelectorAll("#eventModal .dayCheckbox"),
  ]),
  until: /** @type {HTMLInputElement} */ (byId("recurrence_until")),
});

// Reset modal to clean state
function resetModalState() {
  const form = eventForm();
  delete byId("keep_series_times").dataset.filled;
  delete byId("keep_series_repeat").dataset.filled;

  // Save button back in its own container, labelled for a new draft
  positionSaveButton(false, false);

  // Back to the form for a new event: no PATCH/DELETE method, the create address
  form.querySelector('input[name="_method"]')?.remove();
  form.action = "/admin/events";

  // Event type unlocked, and its unavailability marks removed
  const eventTypeSelect = byId("event_type_select");
  unlockField(eventTypeSelect);
  eventTypeSelect.value = "";
  form
    .querySelector('input[name="staff_unavailability[event_type]"]')
    ?.remove();

  const staffSelect = /** @type {HTMLSelectElement} */ (byId("staff_select"));
  unlockField(staffSelect);
  staffSelect.innerHTML = "";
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
  offerScope(false);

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

// The scope of a save is asked of a series alone: with the choices off, a save
// posts none.
function offerScope(offered) {
  const radios = /** @type {NodeListOf<HTMLInputElement>} */ (
    document.querySelectorAll('#eventModal input[name="update_scope"]')
  );
  radios.forEach((radio) => (radio.disabled = !offered));
}

// Helper to switch input names between "event[name]" and "staff_unavailability[name]"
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

// Event and unavailability modes: the field names, the create address unless a
// record is being edited, and what opening a record of the type shows.
const FORM_MODES = {
  unavailability: {
    scope: "staff_unavailability",
    recordPath: "/unavailabilities",
    createPath: "/staff/unavailabilities",
    addressOf: (eventImpl) =>
      `/staff/unavailabilities/${eventImpl._def.extendedProps.recordId}`,
    editLabel: "Edit Unavailability",
    showType: () => {
      lockEventType();
      lockPerson();
    },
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
const formModeOf = (type) =>
  type === "unavailability" ? FORM_MODES.unavailability : FORM_MODES.event;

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

// Lock the event type of an unavailability: the select disabled, the type sent
// in a hidden field instead, and a note saying why
function lockEventType() {
  const eventTypeSelect = byId("event_type_select");
  eventTypeSelect.value = "unavailability";

  const hiddenTypeInput = document.createElement("input");
  hiddenTypeInput.type = "hidden";
  hiddenTypeInput.name = "staff_unavailability[event_type]";
  hiddenTypeInput.id = "event_type_hidden";
  hiddenTypeInput.value = "unavailability";
  eventForm().appendChild(hiddenTypeInput);

  lockField(eventTypeSelect, eventTypeSelect.dataset.typeLocked);
}

// An unavailability stays the person's it is: the field shows them and takes no other.
function lockPerson() {
  const staffSelect = /** @type {HTMLSelectElement} */ (byId("staff_select"));
  lockField(staffSelect, staffSelect.dataset.personLocked);
}

// Disables a field of the dialog, with a note under it that says why and describes it.
function lockField(field, why) {
  field.disabled = true;

  const note = document.createElement("small");
  note.id = `${field.id}_lock_note`;
  note.className = "lock-indicator text-muted d-block mt-1";
  const icon = document.createElement("i");
  icon.className = "fa-solid fa-lock me-1";
  icon.setAttribute("aria-hidden", "true");
  note.append(icon, why);

  field.setAttribute("aria-describedby", note.id);
  field.parentElement.appendChild(note);
}

function unlockField(field) {
  field.disabled = false;
  field.removeAttribute("aria-describedby");
  field.parentElement.querySelector(".lock-indicator")?.remove();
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

// Position save button correctly based on recurrence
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

// Full Calendar Event Helpers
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
  byId("keep_series_repeat").dataset.filled = repeatShown(repeatFields());
}

function openEventForEditing(eventImpl) {
  const dialog = byId("eventModal");
  // Opening, open or closing. A key pressed twice reaches the entry again
  // before the dialog has taken the focus.
  if (dialog.dataset.shown) return;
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
  // the repeat as the feed sent it: none for a single entry
  const { series } = props;
  if (series) fillRepeatFields(series, start);
  fillTraining(props);
  fillStaff(mode.staffOf(props));

  positionSaveButton(Boolean(series), true);
  // an unreadable repeat keeps its choice, and so the answer about its rule
  offerScope(Boolean(series || props.unreadableSeries));
  showPublication(recordPath, props.draft, mode.publishable);
  showDeletion(recordPath, props, deletionStart(eventImpl));

  Modal.getOrCreateInstance(dialog).show();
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

// The start of the clicked occurrence, to delete or replace it: its instant as the feed
// sent it (a series' occurrence) or as the calendar draws it (a single event).
function deletionStart(eventImpl) {
  return (
    eventImpl._def.extendedProps.occurrenceStart ??
    new Date(instantFromCalendar(eventImpl.startStr)).toISOString()
  );
}

// The delete choices: "this and following" only for a series, "all" for one and for
// a series whose repeat cannot be read.
function showDeletion(recordPath, { series, unreadableSeries }, startDate) {
  byId("publish_and_delete_forms").style.display = "flex";
  byId("delete_following_form").style.display = series ? "block" : "none";
  byId("delete_all_form").style.display =
    series || unreadableSeries ? "block" : "none";
  document
    .querySelectorAll(".delete_start_date, .occurrence_start")
    .forEach((input) => {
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
