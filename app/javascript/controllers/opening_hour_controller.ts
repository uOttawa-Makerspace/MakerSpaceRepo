import { Controller } from "@hotwired/stimulus";

// One block of opening hours on the contact pages. A day that is not "open"
// ("closed" or "hidden") turns its times off, such a week turns its days off,
// and a block marked for deletion turns its header and days off. A field that
// is off is not sent, so what is stored in it stays as it is.
export default class extends Controller {
  static targets = [
    "remove",
    "week",
    "heading",
    "days",
    "dayState",
    "dayTimes",
  ];
  declare readonly removeTarget: HTMLInputElement;
  declare readonly weekTarget: HTMLSelectElement;
  declare readonly headingTargets: HTMLFieldSetElement[];
  declare readonly daysTarget: HTMLFieldSetElement;
  declare readonly dayStateTargets: HTMLSelectElement[];
  declare readonly dayTimesTargets: HTMLFieldSetElement[];

  connect() {
    this.update();
  }

  update() {
    const { removeTarget, weekTarget, daysTarget } = this;
    const { headingTargets, dayStateTargets, dayTimesTargets } = this;
    headingTargets.forEach((part) => (part.disabled = removeTarget.checked));
    daysTarget.disabled = removeTarget.checked || weekTarget.value !== "open";
    dayStateTargets.forEach((state, day) => {
      dayTimesTargets[day].disabled = state.value !== "open";
    });
  }
}
