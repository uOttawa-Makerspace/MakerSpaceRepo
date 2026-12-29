import { Controller } from "@hotwired/stimulus";
import type TomSelect from "tom-select";
import { newTomSelect } from "../src/tom_select.js";

// Tell TomSelect to use Bootstrap's classes
const bootstrapClasses = {
  input_class: "form-select",
  invalid_cls: "is-invalid",
};

type PickerSelect = HTMLSelectElement & TomSelect["input"];
type Escape = (text: string) => string;

const lockerLine = (
  data: { size?: string; text?: string; staffOnly?: string },
  escape: Escape,
) => {
  const size = escape(data.size || "");
  const text = escape(data.text || "");
  const staffOnly = data.staffOnly === "true" ? " - Staff only" : "";
  return `<div>Locker ${text} - Size ${size}${staffOnly}</div>`;
};

const userLine = (data: { text: string; role?: string }, escape: Escape) => {
  const role = data.role
    ? `<span class="badge text-bg-primary ms-2">${escape(data.role)}</span>`
    : "";
  return `<div>${escape(data.text)}${role}</div>`;
};

// Turns the locker select and the user select inside its own form into
// searchable pickers. Each form carries its own copy of the controller, so the
// selects need no shared id.
export default class extends Controller {
  static targets = ["locker", "user"];

  lockerTargetConnected(select: PickerSelect) {
    if (select.tomselect) return;
    newTomSelect(select, {
      create: false,
      maxItems: 1,
      ...bootstrapClasses,
      render: { option: lockerLine, item: lockerLine },
    });
  }

  userTargetConnected(select: PickerSelect) {
    if (select.tomselect) return;
    // Search by name or username
    newTomSelect(select, {
      maxItems: 1,
      valueField: "value",
      labelField: "text",
      searchField: ["text"],
      ...bootstrapClasses,
      render: { option: userLine, item: userLine },
    });
  }

  lockerTargetDisconnected(select: PickerSelect) {
    select.tomselect?.destroy();
  }

  userTargetDisconnected(select: PickerSelect) {
    select.tomselect?.destroy();
  }
}
