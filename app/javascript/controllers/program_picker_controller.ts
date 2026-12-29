import { Controller } from "@hotwired/stimulus";
import type TomSelect from "tom-select";
import { removeTomSelect, tomSelectFor } from "../src/tom_select.js";

// The program picker of the sign-up and profile forms: a searchable list of
// programs that shows only the programs of the chosen faculty. The full list
// is the one the page came with. The picker is removed with its page.
export default class extends Controller {
  static targets = ["faculty", "program"];

  declare readonly facultyTarget: HTMLSelectElement;
  declare readonly programTarget: HTMLSelectElement & TomSelect["input"];
  declare optgroups: HTMLOptGroupElement[];

  connect() {
    const program = this.programTarget;
    this.optgroups = [...program.querySelectorAll("optgroup")];
    tomSelectFor(program, {
      maxItems: 1,
      maxOptions: null,
      searchOnKeyUp: true,
    });
  }

  disconnect() {
    removeTomSelect(this.programTarget);
  }

  // Leaves in the program select only the programs of the chosen faculty.
  showPrograms() {
    const { facultyTarget, programTarget } = this;
    programTarget.querySelectorAll("optgroup").forEach((e) => e.remove());
    this.optgroups
      .filter((group) => group.getAttribute("label") === facultyTarget.value)
      .forEach((group) => programTarget.appendChild(group.cloneNode(true)));
    const picker = programTarget.tomselect!;
    picker.clear();
    picker.clearOptions();
    picker.sync();
  }
}
