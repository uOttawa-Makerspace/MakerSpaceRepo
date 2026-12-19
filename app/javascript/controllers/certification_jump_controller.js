import { Controller } from "@hotwired/stimulus";
import { Tab } from "bootstrap";

// The certification quick jump of the volunteer stats page: picking a
// certification shows the skills tab, scrolls to its card and highlights the
// card for two seconds.
export default class extends Controller {
  static targets = ["tab"];

  jump(event) {
    const value = event.target.value;
    if (!value) return;
    const target = this.element.querySelector(`#${CSS.escape(value)}`);
    if (!target) return;
    const t = /** @type {any} */ (this);
    if (t.hasTabTarget) Tab.getOrCreateInstance(t.tabTarget).show();
    target.scrollIntoView({ behavior: "smooth", block: "center" });
    const card = target.querySelector(".card") || target;
    card.classList.add("border-primary", "shadow");
    setTimeout(() => card.classList.remove("border-primary", "shadow"), 2000);
  }
}
