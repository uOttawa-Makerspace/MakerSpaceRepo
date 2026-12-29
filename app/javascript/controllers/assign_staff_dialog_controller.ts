import { Controller } from "@hotwired/stimulus";
import type TomSelect from "tom-select";

// The one assign-staff dialog of the admin job order list. Each row's Assign
// Staff button carries its order's assign URL; opening the dialog from a
// button points the form at that order, clears the staff picked before and
// enables Assign, which the page renders disabled until a row has been chosen.
export default class extends Controller {
  static targets = ["form", "select", "submit"];

  declare readonly formTarget: HTMLFormElement;
  declare readonly selectTarget: HTMLSelectElement & TomSelect["input"];
  declare readonly submitTarget: HTMLInputElement;
  // Bootstrap's modal events name the button that opened the dialog
  declare retarget: (
    event: Event & { relatedTarget?: HTMLElement | null },
  ) => void;

  connect() {
    this.retarget = (event) => this.assignTo(event.relatedTarget);
    this.element.addEventListener("show.bs.modal", this.retarget);
  }

  disconnect() {
    this.element.removeEventListener("show.bs.modal", this.retarget);
  }

  assignTo(button: HTMLElement | null | undefined) {
    const url = button?.dataset.assignStaffUrl;
    if (!url) return;
    const { formTarget, selectTarget, submitTarget } = this;
    formTarget.action = url;
    submitTarget.disabled = false;
    if (selectTarget.tomselect) selectTarget.tomselect.clear();
    else selectTarget.value = "";
  }
}
