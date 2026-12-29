import { Controller } from "@hotwired/stimulus";

// The staff dashboard's user picker sits outside its Sign In (PUT) and View
// (GET) forms: the form submitted carries the picked username in its own
// hidden username field.
export default class extends Controller {
  static targets = ["picker"];

  declare readonly pickerTarget: HTMLSelectElement;

  copy(event: Event & { target: HTMLFormElement }) {
    const field = event.target.elements?.namedItem("username") as
      | HTMLInputElement
      | null
      | undefined;
    if (field) field.value = this.pickerTarget.value;
  }
}
