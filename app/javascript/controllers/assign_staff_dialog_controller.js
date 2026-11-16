import { Controller } from "@hotwired/stimulus";

// The one assign-staff dialog of the admin job order list. Each row's Assign
// Staff button carries its order's assign URL; opening the dialog from a
// button points the form at that order and clears the staff picked before.
export default class extends Controller {
  static targets = ["form", "select"];

  connect() {
    this.retarget = (event) => this.assignTo(event.relatedTarget);
    this.element.addEventListener("show.bs.modal", this.retarget);
  }

  disconnect() {
    this.element.removeEventListener("show.bs.modal", this.retarget);
  }

  /** @param {HTMLElement | null | undefined} button */
  assignTo(button) {
    const url = button?.dataset.assignStaffUrl;
    if (!url) return;
    const { formTarget, selectTarget } = /** @type {any} */ (this);
    formTarget.action = url;
    if (selectTarget.tomselect) selectTarget.tomselect.clear();
    else selectTarget.value = "";
  }
}
