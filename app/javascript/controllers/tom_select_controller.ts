import { Controller } from "@hotwired/stimulus";
import { removeTomSelect, tomSelectFor } from "../src/tom_select.js";
import { tomSelectPreset } from "../src/tom_select_presets.js";
import type { PickerSettings } from "../src/page_locale.js";

// A searchable picker (TomSelect) for its select. The settings come from the
// select's data attributes: data-tom-select-options-value (JSON), over the
// settings of a named preset in data-tom-select-preset-value (shared settings,
// a search of the server, a custom look). The picker is built when the select
// joins the page (tomSelectFor first clears the copied markup of a page Turbo
// restores from its cache) and removed when it leaves, so a Turbo visit to
// another page keeps no picker, and none of its document listeners, behind.
export default class extends Controller {
  static values = { options: Object, preset: String };

  declare readonly optionsValue: PickerSettings;
  declare readonly presetValue: string;

  // connect can run a second time with no disconnect between, for a select
  // that already has its picker (TomSelect's own changes around the select are
  // observed as the select joining again), so tomSelectFor keeps that picker
  // instead of building a second one on the same select.
  connect() {
    const { presetValue, optionsValue } = this;
    tomSelectFor(this.element, {
      ...tomSelectPreset(presetValue, this.element),
      ...optionsValue,
    });
  }

  disconnect() {
    removeTomSelect(this.element);
  }
}
