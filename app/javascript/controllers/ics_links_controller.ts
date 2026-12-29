import { Controller } from "@hotwired/stimulus";

// The list of imported calendar links: adds a blank link row from the template
// and removes a row on its delete button.
export default class extends Controller<HTMLElement> {
  static targets = ["list", "template"];
  declare readonly listTarget: HTMLElement;
  declare readonly templateTarget: HTMLTemplateElement;

  add() {
    this.listTarget.append(this.templateTarget.content.cloneNode(true));
  }

  remove(event: Event & { currentTarget: Element }) {
    event.currentTarget.closest("[data-ics-links-row]")!.remove();
  }
}
