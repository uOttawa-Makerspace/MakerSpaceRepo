import { Controller } from "@hotwired/stimulus";

// The staff dashboard's user picker sits outside its Sign In (PUT) and View
// (GET) forms: the form submitted carries the picked username in its own
// hidden username field.
export default class extends Controller {
  static targets = ["picker"];

  copy(event) {
    const field = event.target.elements?.namedItem("username");
    if (field) field.value = /** @type {any} */ (this).pickerTarget.value;
  }
}
