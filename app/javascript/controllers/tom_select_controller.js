import { Controller } from "@hotwired/stimulus";
import { tomSelectFor } from "../src/tom_select.js";
import { tomSelectPreset } from "../src/tom_select_presets.js";

// A searchable picker (TomSelect) for its select. The settings come from the
// select's data attributes: data-tom-select-options-value (JSON), over the
// settings of a named preset in data-tom-select-preset-value for those that
// need code (a search of the server, a custom look). The picker is built when
// the select joins the page and removed when it leaves, so a Turbo visit to
// another page keeps no picker, and none of its document listeners, behind.
export default class extends Controller {
  static values = { options: Object, preset: String };

  connect() {
    const { presetValue, optionsValue } = /** @type {any} */ (this);
    tomSelectFor(this.element, {
      ...tomSelectPreset(presetValue, this.element),
      ...optionsValue,
    });
  }

  disconnect() {
    /** @type {any} */ (this.element).tomselect?.destroy();
  }
}
