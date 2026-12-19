import { AccessorController } from "../src/accessor_controller.js";

// The access-request form shows its supervisor list, and requires a choice in
// it, only while the Staff identity is chosen.
export default class extends AccessorController {
  static targets = ["supervisor", "choice"];

  /** @param {Event & { target: HTMLInputElement }} event */
  toggle({ target }) {
    const staff = target.value === "Staff";
    this.supervisorTarget.style.display = staff ? "block" : "none";
    this.choiceTarget.required = staff;
  }
}
