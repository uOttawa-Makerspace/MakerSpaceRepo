import { AccessorController } from "../src/accessor_controller.js";

// The saved photos or files listed on an edit form. An item's remove button
// takes the item off the list and adds its id to the hidden field the form
// sends, comma-joined; saving the form removes those items.
export default class extends AccessorController {
  static targets = ["ids", "item"];

  /** @param {Event & { currentTarget: HTMLElement, params: { id: number } }} event */
  remove(event) {
    event.preventDefault();
    this.idsTarget.value += `${event.params.id},`;
    this.itemTargets
      .find((/** @type {HTMLElement} */ item) =>
        item.contains(event.currentTarget),
      )
      ?.remove();
  }
}
