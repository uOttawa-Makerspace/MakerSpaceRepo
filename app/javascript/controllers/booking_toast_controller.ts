import { Toast } from "bootstrap";

import { Controller } from "@hotwired/stimulus";

// The booking page's toast. Its data attributes hold the page's translated
// texts (data-failed-title="Booking failed"); it is red for a problem and green
// for a success.
export default class extends Controller<HTMLElement> {
  static targets = ["title", "text"];
  declare readonly titleTarget: HTMLElement;
  declare readonly textTarget: HTMLElement;

  // The page's text of that name, or "" when it has none.
  text(name: string) {
    return this.element.dataset[name] ?? "";
  }

  // Shows the text under the page's title of that name.
  show(titleName: string, text: string, success = false) {
    const [on, off] = success ? ["success", "danger"] : ["danger", "success"];
    const header = this.element.querySelector(".toast-header");
    for (const el of [this.element, header]) {
      el?.classList.add(`text-bg-${on}`);
      el?.classList.remove(`text-bg-${off}`);
    }
    this.titleTarget.innerText = this.text(titleName);
    this.textTarget.innerText = text;
    Toast.getOrCreateInstance(this.element).show();
  }
}
