import { isHexColour } from "./calendar_background";
import { newTomSelect } from "./tom_select.js";

// The "Assigned Staff" field of one opening of the event dialog, from "show" to
// "hidden": whom the dialog showed as assigned, the ranked list and the picker.
// All of it ends with the opening, so an answer that comes later has nothing to
// draw.

const PICKER_OPTIONS = {
  plugins: ["remove_button", "restore_on_backspace"],
  render: { option: renderOption },
  onItemAdd: function () {
    this.setTextboxValue("");
  },
  valueField: "value",
  labelField: "text",
  searchField: ["text"],
  create: false,
};

function renderOption(data, escape) {
  const color = isHexColour(data.color) ? data.color : "inherit";
  const unavailableDates = (data.unavailableDates || "")
    .split(",")
    .filter(Boolean);
  const firstDate = unavailableDates[0]
    ? new Date(unavailableDates[0]).toLocaleDateString(undefined, {
        timeZone: "America/Toronto",
      })
    : null;
  const moreDates =
    unavailableDates.length > 1 ? `+${unavailableDates.length - 1}` : "";

  return `<div style="color: ${color}">
                    ${escape(data.text)} 
                    ${firstDate ? `<span style='color:red;'> (Unavailable ${firstDate}${moreDates})</span>` : ""}
                  </div>`;
}

function newOption(text, value) {
  const option = document.createElement("option");
  option.value = value;
  option.textContent = text;
  return option;
}

const selectedValues = (select) =>
  Array.from(select.selectedOptions, (option) => option.value);

function optionOf(person, chosen) {
  const option = newOption(person.label ?? person.name, person.id);
  option.dataset.color = person.color;
  option.dataset.unavailableDates = String(person.unavailableStarts);
  option.selected = chosen.includes(option.value);
  return option;
}

// The space's staff as the server ranks them, null when it gives no answer.
async function rankedStaff(query) {
  try {
    const response = await fetch(`/admin/calendar/staff_conflicts?${query}`, {
      headers: { Accept: "application/json" },
    });
    if (!response.ok) throw new Error(`staff ranking ${response.status}`);
    return await response.json();
  } catch (error) {
    console.error(error);
    return null;
  }
}

// The person with `note` behind their name, in the list only.
const noted = (person, note) => ({
  ...person,
  label: `${person.name} ${note}`,
});

export class EventStaff {
  #select;
  #listed; // the space's staff as the page lists them
  #ranked; // the same, as the latest answer ranks them
  #assigned; // the people the dialog showed as assigned when it opened
  #shownFields;
  #asked = 0; // the number of the latest question
  #picker;
  #several; // whether the picker takes several people
  #chosenForEvent = [];

  constructor(select) {
    this.#select = select;
    this.#listed = JSON.parse(select.dataset.staff || "[]");
    this.#ranked = this.#listed;
    // "Unassigned" (0) and a deleted account (no id) are no option
    this.#assigned = Array.from(select.selectedOptions)
      .filter((option) => Number(option.value) > 0)
      .map((option) => ({ id: option.value, name: option.textContent }));
    this.#shownFields = this.#sayWhomItShowed(select.closest("form"));
    this.#draw();
  }

  // Asks which of the space's staff are unavailable, redraws the list with the
  // answer and tells `onAnswer` whether there was one. Only the latest question
  // counts, and none once the opening has ended.
  async rank(query, onAnswer) {
    const question = ++this.#asked;
    delete this.#select.dataset.ranked;
    const ranked = await rankedStaff(query);
    if (question !== this.#asked) return;
    // without an answer the list must not keep the labels of an earlier one
    this.#ranked = ranked ?? this.#listed;
    this.#draw();
    // the list shows the latest answer; the value names what it was asked
    if (ranked) this.#select.dataset.ranked = query.toString();
    onAnswer(ranked !== null);
  }

  // The field takes several people for an event and one for an
  // unavailability. A picker cannot change that, so it is drawn anew: nobody
  // is chosen for an unavailability, and an event gets its people back.
  followType() {
    const several = this.#select.multiple;
    if (several === this.#several) return;
    // the picker's own list: its getValue reads the select, already switched
    const chosen = [...this.#picker.items];
    this.#dropPicker();
    if (several) {
      this.#draw(this.#chosenForEvent.length ? this.#chosenForEvent : chosen);
    } else {
      this.#chosenForEvent = chosen;
      this.#draw([]);
    }
  }

  // Every name an automatic title of this event may hold.
  get names() {
    return [...this.#listed, ...this.#assigned].map((person) => person.name);
  }

  end() {
    this.#asked += 1;
    this.#dropPicker();
    this.#shownFields.forEach((field) => field.remove());
    delete this.#select.dataset.ranked;
  }

  // The form says whom it showed, so that saving removes only people who
  // were seen and taken off. The empty value says so when it showed nobody.
  #sayWhomItShowed(form) {
    return ["", ...this.#assigned.map((person) => person.id)].map((id) => {
      const field = document.createElement("input");
      field.type = "hidden";
      field.name = "shown_staff[]";
      field.value = id;
      form.append(field);
      return field;
    });
  }

  // The ranked list, then the assigned people it does not hold. Somebody whose
  // linked calendar could not be read is said to be so behind their name, for
  // what it holds does not count in the ranking.
  #people() {
    const { unreadableCalendar, unlistedStaff } = this.#select.dataset;
    const ranked = this.#ranked.map((person) =>
      person.unreadableCalendars ? noted(person, unreadableCalendar) : person,
    );
    const listed = new Set(this.#ranked.map((person) => String(person.id)));
    const unlisted = this.#assigned
      .filter((person) => !listed.has(person.id))
      .map((person) =>
        noted({ ...person, unavailableStarts: [] }, unlistedStaff),
      );
    return [...ranked, ...unlisted];
  }

  // Writes the options and draws the picker, with `chosen` chosen.
  #draw(chosen = selectedValues(this.#select)) {
    this.#writeOptions(chosen);
    if (this.#picker) this.#redrawPicker();
    else this.#startPicker();
  }

  #writeOptions(chosen) {
    const select = this.#select;
    const options = this.#people().map((person) => optionOf(person, chosen));
    // a single select with nothing chosen would take its first option
    if (!select.multiple) {
      options.unshift(newOption(select.dataset.selectPerson, ""));
    } else if (options.length === 0) {
      options.push(newOption("No staff yet", ""));
    }
    select.replaceChildren(...options);
  }

  #startPicker() {
    this.#several = this.#select.multiple;
    this.#picker = newTomSelect(this.#select, PICKER_OPTIONS);
    this.#describePicker();
  }

  // What describes the field describes the box the picker draws for it.
  #describePicker() {
    const by = this.#select.getAttribute("aria-describedby");
    if (by) this.#picker.control_input.setAttribute("aria-describedby", by);
  }

  #redrawPicker() {
    this.#picker.sync();
    this.#picker.clearOptions();
    this.#picker.addOption(
      Array.from(this.#select.options)
        // the line for nobody is the placeholder, not a choice
        .filter((option) => option.value)
        .map((option) => ({
          value: option.value,
          text: option.textContent,
          color: option.dataset.color,
          unavailableDates: option.dataset.unavailableDates,
        })),
    );
    // an answer can arrive while the list is open: draw it again
    this.#picker.refreshOptions(false);
  }

  #dropPicker() {
    this.#picker.destroy();
    this.#picker = null;
  }
}
