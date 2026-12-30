import { Controller } from "@hotwired/stimulus";

// The saved photos or files listed on an edit form. An item's remove button
// takes the item off the list and adds its id to the hidden field the form
// sends, comma-joined; saving the form removes those items.
export default class extends Controller {
  static targets = ["ids", "item"];

  declare readonly idsTarget: HTMLInputElement;
  declare readonly itemTargets: HTMLElement[];

  remove(
    event: Event & { currentTarget: HTMLElement; params: { id: number } },
  ) {
    event.preventDefault();
    this.idsTarget.value += `${event.params.id},`;
    this.itemTargets
      .find((item) => item.contains(event.currentTarget))
      ?.remove();
  }
}
