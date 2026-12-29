import { Controller } from "@hotwired/stimulus";
import type TomSelect from "tom-select";
import { tomSelectFor } from "../src/tom_select.js";

// The searchable staff picker of a job order's assign form (on the order page
// and in the admin list's dialog). The picker is built when the select joins
// the page and removed when it leaves, so a Turbo visit to another page keeps
// no picker, and none of its document and window listeners, behind.
type Staff = { name: string };
type Escape = (text: string) => string;

export default class extends Controller<
  HTMLSelectElement & TomSelect["input"]
> {
  connect() {
    tomSelectFor(this.element, this.#pickerOptions());
  }

  disconnect() {
    this.element.tomselect?.destroy();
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
        item: (data: Staff, escape: Escape) =>
          `<div class="bg-body-secondary rounded-2 p-1">${escape(data.name)}</div>`,
        option: (data: Staff, escape: Escape) =>
          `<div>${escape(data.name)}</div>`,
      },
    };
  }
}
