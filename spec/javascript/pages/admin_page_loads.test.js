// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";

const sortables = [];
vi.mock("sortablejs", () => ({
  default: class {
    constructor(el, options) {
      this.el = el;
      this.options = options;
      this.option = vi.fn();
      sortables.push(this);
    }
  },
}));
vi.mock("datatables.net-bs5", () => ({
  default: class {
    static ext = {};
  },
}));

const $ = (id) => document.getElementById(id);

// Each example imports a page script afresh over its page, without a
// turbo:load, as Turbo does when it adds the script on a visit after that
// visit's turbo:load. The listeners of the import are removed afterwards.
const documentListeners = [];
async function importOver(html, entrypoint) {
  document.body.innerHTML = html;
  sortables.length = 0;
  vi.resetModules();
  const listen = vi.spyOn(document, "addEventListener");
  await import(`../../../app/javascript/entrypoints/${entrypoint}.js`);
  documentListeners.push(...listen.mock.calls.map(([type, fn]) => [type, fn]));
  listen.mockRestore();
}
const turboLoad = () => document.dispatchEvent(new Event("turbo:load"));

afterEach(() => {
  for (const [type, fn] of documentListeners.splice(0)) {
    document.removeEventListener(type, fn);
  }
});

describe("contact info form over two loads of the same page", () => {
  const page = `
    <input type="checkbox" id="closed">
    <fieldset id="hours" data-toggled-by="#closed"></fieldset>
    <div id="openingHours"></div>
    <template id="newOpeningHourSubForm"><input name="CHILDINDEX"></template>
    <button id="addNewOpeningHour"></button>`;

  it("adds one opening hour form per click", async () => {
    await importOver(page, "contact_infos");
    turboLoad();
    $("addNewOpeningHour").click();
    expect($("openingHours").children).toHaveLength(1);
  });

  it("listens to the checkbox once and disables its fieldset", async () => {
    await importOver(page, "contact_infos");
    turboLoad();
    const changes = vi.fn();
    $("closed").addEventListener("change", changes);
    turboLoad();
    expect(changes).not.toHaveBeenCalled();
    $("closed").checked = true;
    $("closed").dispatchEvent(new Event("change"));
    expect($("hours").disabled).toBe(true);
  });
});

describe("contact info opening hours", () => {
  const page = `
    <input type="checkbox" id="closed" checked>
    <fieldset id="hours" data-toggled-by="#closed #missing"></fieldset>
    <div id="openingHours">
      <div class="alert"></div>
      <template id="newOpeningHourSubForm">
        <input name="hours[CHILDINDEX][title]" value="x">
        <input type="checkbox" id="day_closed">
        <fieldset class="day" data-toggled-by="#day_closed"></fieldset>
      </template>
    </div>
    <button id="addNewOpeningHour"></button>`;

  it("disables a fieldset whose checkbox starts checked, skipping a checkbox not on the page", async () => {
    await importOver(page, "contact_infos");
    expect($("hours").disabled).toBe(true);
  });

  it("numbers each new form apart from the blocks already on the page, and shows it", async () => {
    await importOver(page, "contact_infos");
    // A block the server rendered: its index is the number the list's children would give.
    $("openingHours").insertAdjacentHTML(
      "afterbegin",
      '<input name="hours[2][title]">',
    );
    $("addNewOpeningHour").click();
    $("addNewOpeningHour").click();
    const added = $("openingHours").lastElementChild;
    expect(added.querySelector("input[name]")).not.toBeNull();
    const names = [
      ...document.querySelectorAll("#openingHours input[name]"),
    ].map((input) => input.name);
    expect(new Set(names).size).toBe(3);
    expect(names).not.toContain("hours[CHILDINDEX][title]");
  });

  it("keeps the values the template was rendered with", async () => {
    await importOver(page, "contact_infos");
    $("addNewOpeningHour").click();
    const added = $("openingHours").lastElementChild;
    expect(added.querySelector("input[name]").value).toBe("x");
  });

  it("binds the fieldsets of a new form to the checkbox of that form", async () => {
    await importOver(page, "contact_infos");
    $("addNewOpeningHour").click();
    const added = $("openingHours").lastElementChild;
    const fieldset = added.querySelector("fieldset.day");
    const own = added.querySelector('input[type="checkbox"]');
    own.checked = true;
    own.dispatchEvent(new Event("change"));
    expect(fieldset.disabled).toBe(true);
  });
});

describe("question form over two loads of the same page", () => {
  it("listens to the picture input once", async () => {
    await importOver('<input type="file" id="pictureInput">', "questions");
    const listen = vi.spyOn($("pictureInput"), "addEventListener");
    turboLoad();
    expect(listen).not.toHaveBeenCalled();
  });
});

describe("learning module list over two loads of the same page", () => {
  it("makes the list sortable once", async () => {
    await importOver(
      '<input type="checkbox" data-order="a"><div data-order-container="a"></div>',
      "learning_modules",
    );
    turboLoad();
    expect(sortables).toHaveLength(1);
  });
});
