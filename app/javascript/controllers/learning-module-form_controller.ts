import { Controller } from "@hotwired/stimulus";

import { bindInputRows } from "../src/input_rows.js";

// Behaviour of the new/edit learning module form. It reads and changes only
// the form it is attached to, so it works however the page was reached.
export default class extends Controller {
  static targets = ["scormToggle", "scormSection", "regularSection"];

  connect() {
    bindInputRows(this.element.querySelector<HTMLElement>("#new-photo-input"));
    this.toggleScorm();
  }

  removeImage(event: Event) {
    (event.currentTarget as Element).closest(".image-item")!.remove();
  }

  removeVideo(event: Event) {
    (event.currentTarget as Element).closest(".video-item")!.remove();
  }

  // Targets are read through Stimulus' `targets` set rather than the generated
  // `...Target` getters.
  toggleScorm() {
    const toggle = this.targets.find("scormToggle") as
      | HTMLInputElement
      | undefined;
    if (!toggle) return;
    const isScorm = toggle.checked;
    this.setSection(this.sectionTarget("scormSection"), isScorm);
    this.setSection(this.sectionTarget("regularSection"), !isScorm);
  }

  sectionTarget(name: string) {
    return this.targets.find(name) as HTMLFieldSetElement;
  }

  setSection(section: HTMLFieldSetElement, active: boolean) {
    section.style.display = active ? "" : "none";
    section.disabled = !active;
  }
}
