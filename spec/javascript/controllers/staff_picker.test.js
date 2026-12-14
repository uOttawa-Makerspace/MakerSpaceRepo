// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

const pickers = [];
vi.mock("tom-select", () => ({
  default: class {
    constructor(el, config) {
      this.el = el;
      this.config = config;
      this.destroy = vi.fn(() => delete el.tomselect);
      el.tomselect = this;
      pickers.push(this);
    }
  },
}));

const { default: StaffPicker } =
  await import("../../../app/javascript/controllers/staff_picker_controller.js");

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
  pickers.length = 0;
});

const staffSelect = (id) =>
  `<select id="jo-staff-select-${id}" class="jo-staff-select" name="staff_id" data-controller="staff-picker"><option value="1">Staffer</option></select>`;

async function mount(html) {
  document.body.innerHTML = html;
  application = Application.start();
  application.register("staff-picker", StaffPicker);
  await settle();
}

// The staff picker of a job order's assign form.
describe("staff picker", () => {
  it("builds a picker for each staff select", async () => {
    await mount(staffSelect(1) + staffSelect(2));
    expect(pickers.map((p) => p.el.id)).toEqual([
      "jo-staff-select-1",
      "jo-staff-select-2",
    ]);
  });

  it("searches staff by name and shows the name, escaped", async () => {
    await mount(staffSelect(1));
    const { config } = pickers[0];
    expect(config).toMatchObject({
      searchField: ["name"],
      valueField: "id",
      labelField: "name",
      maxOptions: 10,
      closeAfterSelect: true,
      create: false,
    });
    const escape = (text) => text.replaceAll("<", "&lt;");
    expect(config.render.option({ name: "<b>" }, escape)).toBe(
      "<div>&lt;b></div>",
    );
    expect(config.render.item({ name: "Ann" }, escape)).toContain(">Ann</div>");
  });

  it("removes the picker when the select leaves the page", async () => {
    await mount(staffSelect(1));
    const [picker] = pickers;
    document.body.innerHTML = "<p>another page</p>";
    await settle();
    expect(picker.destroy).toHaveBeenCalledTimes(1);
  });

  it("builds one picker each time the page is drawn, removing the last one", async () => {
    await mount(staffSelect(1));
    document.body.innerHTML = staffSelect(1);
    await settle();
    expect(pickers).toHaveLength(2);
    expect(pickers[0].destroy).toHaveBeenCalledTimes(1);
    expect(pickers[1].destroy).not.toHaveBeenCalled();
  });
});
