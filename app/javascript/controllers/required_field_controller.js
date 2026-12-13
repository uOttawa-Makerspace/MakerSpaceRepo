import { AccessorController } from "../src/accessor_controller.js";

// A required field's own visible message, beside the browser's bubble: shown
// when the browser refuses the form because the field is empty, and hidden
// again once the field is filled.
export default class extends AccessorController {
  static targets = ["message"];

  show() {
    this.messageTarget.hidden = false;
  }

  /** @param {Event & { currentTarget: any }} event */
  refresh(event) {
    if (event.currentTarget.validity.valid) this.messageTarget.hidden = true;
  }
}
