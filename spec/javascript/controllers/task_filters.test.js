// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { Application } from "@hotwired/stimulus";

const { default: TaskFilters } =
  await import("../../../app/javascript/controllers/task_filters_controller.js");

const $ = (id) => document.getElementById(id);
let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

async function mount(html) {
  application?.stop();
  document.body.innerHTML = html;
  application = Application.start();
  application.register("task-filters", TaskFilters);
  await settle();
}

afterEach(() => {
  application?.stop();
  application = null;
  document.body.innerHTML = "";
});

const options = (values) =>
  values.map((v) => `<option value="${v}">${v}</option>`).join("");
const select = (id, target, values, extra = "") =>
  `<select id="${id}" ${extra} data-task-filters-target="${target}" data-action="change->task-filters#filter"><option value=""></option>${options(values)}</select>`;
const search = `<input id="taskSearchInput" data-task-filters-target="search" data-action="input->task-filters#filter">`;
const card = (id, attrs) =>
  `<div class="task-item-card-col" id="${id}" ${attrs}></div>`;
const cards = `
  ${card("welding", 'data-searchable-text="Weld a frame" data-space="Garage" data-category="Build" data-certifications="Welding, Safety"')}
  ${card("paint", 'data-searchable-text="Paint the wall" data-space="Studio" data-category="Care" data-certifications="Safety"')}
  ${card("bare", "")}`;
const page = `
  <div id="volunteerTasksIndex" data-controller="task-filters">
    ${select("spaceFilter", "space", ["Studio", "Garage", "Stud", "sTUDIO"])}
    ${select("categoryFilter", "category", ["Build", "bUILD"])}
    ${select("certFilter", "certs", ["Welding", "Safety", "weld", "SAFE"], "multiple")}
    ${search}
    ${cards}
  </div>`;

const visible = () =>
  [...document.querySelectorAll(".task-item-card-col")]
    .filter((c) => c.style.display !== "none")
    .map((c) => c.id);

function pick(id, ...values) {
  [...$(id).options].forEach((o) => (o.selected = values.includes(o.value)));
  $(id).dispatchEvent(new Event("change", { bubbles: true }));
}

function type(text) {
  $("taskSearchInput").value = text;
  $("taskSearchInput").dispatchEvent(new Event("input", { bubbles: true }));
}

// The task index filters: the search box and the space, category and
// certification selects (pickers whose select keeps the picked values).
describe("task index filters", () => {
  beforeEach(() => mount(page));

  it("filters by the search text, ignoring case", () => {
    type("  WELD ");
    expect(visible()).toEqual(["welding"]);
  });

  it("filters by space and by category", () => {
    pick("spaceFilter", "Studio");
    expect(visible()).toEqual(["paint"]);
    pick("spaceFilter", "");
    pick("categoryFilter", "Build");
    expect(visible()).toEqual(["welding"]);
  });

  it("filters by any selected certification", () => {
    pick("certFilter", "Welding");
    expect(visible()).toEqual(["welding"]);
    pick("certFilter", "Welding", "Safety");
    expect(visible()).toEqual(["welding", "paint"]);
    pick("certFilter");
    expect(visible()).toEqual(["welding", "paint", "bare"]);
  });

  it("combines the filters", () => {
    pick("spaceFilter", "Garage");
    type("paint");
    expect(visible()).toEqual([]);
  });

  it("matches the space and category whatever their case", () => {
    pick("spaceFilter", "sTUDIO");
    expect(visible()).toEqual(["paint"]);
    pick("spaceFilter", "");
    pick("categoryFilter", "bUILD");
    expect(visible()).toEqual(["welding"]);
  });

  it("matches the space exactly, not by part of its name", () => {
    pick("spaceFilter", "Stud");
    expect(visible()).toEqual([]);
  });

  it("matches a certification by part of its name, whatever its case", () => {
    pick("certFilter", "weld");
    expect(visible()).toEqual(["welding"]);
    pick("certFilter", "SAFE");
    expect(visible()).toEqual(["welding", "paint"]);
  });

  it("matches the search text anywhere in the card text", () => {
    type("the w");
    expect(visible()).toEqual(["paint"]);
    type("   ");
    expect(visible()).toEqual(["welding", "paint", "bare"]);
  });

  it("shows a hidden card again once it matches", () => {
    pick("spaceFilter", "Studio");
    pick("spaceFilter", "Garage");
    expect(visible()).toEqual(["welding"]);
    expect($("welding").style.display).toBe("");
  });
});

describe("task index filters on a partial page", () => {
  it("filters only the cards inside the task index", async () => {
    await mount(`${page}${card("outside", 'data-space="Garage"')}`);
    pick("spaceFilter", "Studio");
    expect(visible()).toEqual(["paint", "outside"]);
  });

  it("filters by the selects alone on a page without the search box", async () => {
    await mount(`<div data-controller="task-filters">
      ${select("spaceFilter", "space", ["Garage", "Studio"])}
      ${card("a", 'data-space="Garage"')}${card("b", 'data-space="Studio"')}
    </div>`);
    pick("spaceFilter", "Garage");
    expect(visible()).toEqual(["a"]);
  });

  it("filters by the search box alone on a page without the selects", async () => {
    await mount(`<div data-controller="task-filters">
      ${search}
      ${card("a", 'data-searchable-text="Sweep"')}${card("b", 'data-searchable-text="Mop"')}
    </div>`);
    type("mop");
    expect(visible()).toEqual(["b"]);
  });
});
