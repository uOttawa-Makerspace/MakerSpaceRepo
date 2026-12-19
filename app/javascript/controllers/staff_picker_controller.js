import { Controller } from "@hotwired/stimulus";
import { tomSelectFor } from "../src/tom_select.js";

// The searchable staff picker of a job order's assign form (on the order page
// and in the admin list's dialog). The picker is built when the select joins
// the page and removed when it leaves, so a Turbo visit to another page keeps
// no picker, and none of its document and window listeners, behind.
export default class extends Controller {
  connect() {
    tomSelectFor(this.element, this.#pickerOptions());
  }

  disconnect() {
    /** @type {any} */ (this.element).tomselect?.destroy();
  }

  // A fresh set for each picker: TomSelect keeps the object it is given.
  #pickerOptions() {
    return {
      searchField: ["name"],
      valueField: "id",
      labelField: "name",
      maxOptions: 10,
      searchPlaceholder: "Choose staff...",
      closeAfterSelect: true,
      create: false,
      render: {
        item: (data, escape) =>
          `<div class="bg-body-secondary rounded-2 p-1">${escape(data.name)}</div>`,
        option: (data, escape) => `<div>${escape(data.name)}</div>`,
      },
    };
  }
}
