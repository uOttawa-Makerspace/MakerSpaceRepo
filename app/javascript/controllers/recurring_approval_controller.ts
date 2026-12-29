import { Controller } from "@hotwired/stimulus";

// One row of the modal: a checked box for the booking and the date as its label, in plain text.
function dateRow([id, label]: [number, string]) {
  const row = document.createElement("div");
  row.className = "form-check p-2 border rounded";
  const box = document.createElement("input");
  box.className = "form-check-input";
  box.type = "checkbox";
  box.name = "sub_space_booking_ids[]";
  box.value = String(id);
  box.id = `rc_${id}`;
  box.defaultChecked = true;
  const text = document.createElement("label");
  text.className = "form-check-label w-100";
  text.htmlFor = box.id;
  text.textContent = label;
  row.append(box, text);
  return row;
}

// The modal that approves chosen dates of a recurring series: when it opens it
// lists the dates of the series whose button opened it (that button's
// data-dates), each with a checked box, and its buttons tick or clear them all.
export default class extends Controller<HTMLElement> {
  static targets = ["dates"];
  declare readonly datesTarget: HTMLElement;

  fill(event: Event & { relatedTarget: HTMLElement }) {
    const dates: [number, string][] = JSON.parse(
      event.relatedTarget.dataset.dates!,
    );
    this.datesTarget.replaceChildren(...dates.map(dateRow));
  }

  tick({ params: { checked } }: { params: { checked: boolean } }) {
    const boxes = this.element.querySelectorAll<HTMLInputElement>(
      'input[type="checkbox"]',
    );
    boxes.forEach((box) => (box.checked = checked));
  }
}
