import { Controller } from "@hotwired/stimulus";

// A select-all box that ticks or clears every row box of its table.
export default class extends Controller {
  static targets = ["row"];

  declare readonly rowTargets: HTMLInputElement[];

  toggle(event: Event & { currentTarget: HTMLInputElement }) {
    this.rowTargets.forEach(
      (box) => (box.checked = event.currentTarget.checked),
    );
  }
}
