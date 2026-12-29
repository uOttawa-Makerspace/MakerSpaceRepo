import { Controller } from "@hotwired/stimulus";

type Field = HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement;

// A required field's own visible message, beside the browser's bubble: shown
// when the browser refuses the form because the field is empty, and hidden
// again once the field is filled.
export default class extends Controller {
  static targets = ["message"];

  declare readonly messageTarget: HTMLElement;

  show() {
    this.messageTarget.hidden = false;
  }

  refresh(event: Event & { currentTarget: Field }) {
    if (event.currentTarget.validity.valid) this.messageTarget.hidden = true;
  }

  // A text field that only spaces do not fill: the browser refuses it with the
  // field's own message, as it refuses an empty one.
  refuseBlank(event: Event & { currentTarget: Field }) {
    const field = event.currentTarget;
    field.setCustomValidity(
      field.value.trim() === "" ? this.messageTarget.textContent!.trim() : "",
    );
    this.refresh(event);
  }
}
