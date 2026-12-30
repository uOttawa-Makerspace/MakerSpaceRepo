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
// Found by name, whichever ending the script has.
const entrypoints = import.meta.glob(
  "../../../app/javascript/entrypoints/*.{js,ts}",
);
const importEntrypoint = (name) =>
  Object.entries(entrypoints).find(
    ([path]) => path.replace(/^.*\/|\.[jt]s$/g, "") === name,
  )[1]();

async function importOver(html, entrypoint) {
  document.body.innerHTML = html;
  sortables.length = 0;
  vi.resetModules();
  const listen = vi.spyOn(document, "addEventListener");
  await importEntrypoint(entrypoint);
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
    <div id="openingHours"></div>
    <template id="newOpeningHourSubForm"><input name="CHILDINDEX"></template>
    <button id="addNewOpeningHour"></button>`;

  it("adds one opening hour form per click", async () => {
    await importOver(page, "contact_infos");
    turboLoad();
    $("addNewOpeningHour").click();
    expect($("openingHours").children).toHaveLength(1);
  });
});

describe("contact info opening hours", () => {
  const page = `
    <div id="openingHours">
      <div class="alert"></div>
      <template id="newOpeningHourSubForm">
        <input name="hours[CHILDINDEX][title]" value="x">
      </template>
    </div>
    <button id="addNewOpeningHour"></button>`;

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
