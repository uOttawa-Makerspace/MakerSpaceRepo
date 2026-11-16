import { Controller } from "@hotwired/stimulus";

// The staff dashboard's user picker sits outside its Sign In (PUT) and View
// (GET) forms: the form submitted carries the picked username in its own
// hidden field.
export default class extends Controller {
  static targets = ["picker", "username"];

  copy(event) {
    const { usernameTargets, pickerTarget } = /** @type {any} */ (this);
    const field = usernameTargets.find((f) => event.target.contains(f));
    if (field) field.value = pickerTarget.value;
  }
}
