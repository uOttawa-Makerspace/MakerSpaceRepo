import { Controller } from "@hotwired/stimulus";

// The access-request form shows its supervisor list, and requires a choice in
// it, only while the Staff identity is chosen.
export default class extends Controller {
  static targets = ["supervisor", "choice"];

  declare readonly supervisorTarget: HTMLElement;
  declare readonly choiceTarget: HTMLSelectElement;

  toggle({ target }: Event & { target: HTMLInputElement }) {
    const staff = target.value === "Staff";
    this.supervisorTarget.style.display = staff ? "block" : "none";
    this.choiceTarget.required = staff;
  }
}
