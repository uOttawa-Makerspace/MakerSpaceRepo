// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

const selects = [];
vi.mock("tom-select", () => ({
  default: class {
    constructor(el, config) {
      this.el = el;
      this.config = config;
      this.cleared = 0;
      this.optionsCleared = 0;
      this.synced = 0;
      this.destroyed = 0;
      el.tomselect = this;
      selects.push(this);
    }
    clear() {
      this.cleared++;
    }
    clearOptions() {
      this.optionsCleared++;
    }
    sync() {
      this.synced++;
    }
    getValue() {
      return "";
    }
    get settings() {
      return { labelField: "text" };
    }
    destroy() {
      this.destroyed++;
      delete this.el.tomselect;
    }
  },
}));

const { default: ProgramPicker } =
  await import("../../../app/javascript/controllers/program_picker_controller.js");

const $ = (id) => document.getElementById(id);
let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

async function mount(html) {
  document.body.innerHTML = html;
  selects.length = 0;
  application = Application.start();
  application.register("program-picker", ProgramPicker);
  await settle();
}

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
});

const chooseFaculty = (value) => {
  $("user_faculty").value = value;
  $("user_faculty").dispatchEvent(new Event("change"));
};

const page = `
  <fieldset data-controller="program-picker">
    <select id="user_faculty" data-program-picker-target="faculty" data-action="program-picker#showPrograms"><option value="Eng">Eng</option><option value="Sci">Sci</option></select>
    <select id="user_program" data-program-picker-target="program">
      <optgroup label="Eng"><option>Civil</option></optgroup>
      <optgroup label="Sci"><option>Physics</option></optgroup>
    </select>
  </fieldset>`;

// The program select of the sign-up and profile forms, narrowed to the
// programs of the chosen faculty.
describe("program picker", () => {
  beforeEach(() => mount(page));

  it("decorates the program select with its options", () => {
    expect(selects).toHaveLength(1);
    expect(selects[0].el).toBe($("user_program"));
    expect(selects[0].config).toEqual({
      refreshThrottle: 0,
      maxItems: 1,
      maxOptions: null,
      searchOnKeyUp: true,
    });
  });

  it("offers only the programs of the chosen faculty", () => {
    chooseFaculty("Sci");
    const groups = [...$("user_program").querySelectorAll("optgroup")];
    expect(groups.map((g) => g.label)).toEqual(["Sci"]);
    expect(selects[0]).toMatchObject({
      cleared: 1,
      optionsCleared: 1,
      synced: 1,
    });
  });

  it("can offer a faculty's programs again after another faculty", () => {
    chooseFaculty("Sci");
    chooseFaculty("Eng");
    const groups = [...$("user_program").querySelectorAll("optgroup")];
    expect(groups.map((g) => g.label)).toEqual(["Eng"]);
  });

  it("offers no programs for a faculty without any", () => {
    $("user_faculty").insertAdjacentHTML(
      "beforeend",
      '<option value="Art">Art</option>',
    );
    chooseFaculty("Art");
    expect($("user_program").querySelectorAll("optgroup")).toHaveLength(0);
  });

  it("removes the picker when the form leaves the page", async () => {
    const [picker] = selects;
    const program = $("user_program");
    document.body.innerHTML = "<p>another page</p>";
    await settle();
    expect(picker.destroyed).toBe(1);
    expect(program.tomselect).toBeUndefined();
  });

  it("builds one picker each time the form is drawn again", async () => {
    document.body.innerHTML = page;
    await settle();
    expect(selects).toHaveLength(2);
    expect(selects[0].destroyed).toBe(1);
    expect(selects[1].destroyed).toBe(0);
  });
});
