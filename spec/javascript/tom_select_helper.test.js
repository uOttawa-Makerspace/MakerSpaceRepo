// @vitest-environment happy-dom
import { describe, expect, it, vi } from "vitest";

const selects = [];
vi.mock("tom-select", () => ({
  default: class {
    constructor(el, config) {
      this.el = el;
      this.config = config;
      // the real TomSelect gives its control the select's tabindex, then -1 to the select
      this.tabIndex = el.tabIndex || 0;
      el.tabIndex = -1;
      el.tomselect = this;
      selects.push(this);
    }
  },
}));

const { newTomSelect } = await import("../../app/javascript/src/tom_select.js");

const $ = (id) => document.getElementById(id);
// Draws the page and builds the picker of its user_id select.
const load = (html) => {
  document.body.innerHTML = html;
  selects.length = 0;
  newTomSelect($("user_id"), {});
};
const byId = (id) => selects.find((s) => s.el.id === id);

// newTomSelect over a select a page restored from the Turbo cache carries.
describe("newTomSelect", () => {
  it("replaces the copied picker of a form select on a page restored from the cache", () => {
    load(
      `<select id="user_id" class="form-select tomselected ts-hidden-accessible"></select><div class="ts-wrapper" id="copy"></div><div id="next"></div>`,
    );
    expect(selects.map((s) => s.el.id)).toEqual(["user_id"]);
    expect($("copy")).toBeNull();
    expect($("next")).not.toBeNull();
    expect($("user_id").className).toBe("form-select");
  });

  it("lets the new picker of a copied select be reached with Tab", () => {
    load(
      `<select id="user_id" class="tomselected ts-hidden-accessible" tabindex="-1" data-view-tabindex=""></select><div class="ts-wrapper"></div>`,
    );
    expect(byId("user_id").tabIndex).toBe(0);
  });

  it("lets the new picker of a copied select without a kept tabindex be reached with Tab", () => {
    load(
      `<select id="user_id" class="tomselected ts-hidden-accessible" tabindex="-1"></select><div class="ts-wrapper"></div>`,
    );
    expect(byId("user_id").tabIndex).toBe(0);
  });

  it("gives the new picker of a copied select the tabindex the view set", () => {
    load(
      `<select id="user_id" class="tomselected ts-hidden-accessible" tabindex="-1" data-view-tabindex="3"></select><div class="ts-wrapper"></div>`,
    );
    expect(byId("user_id").tabIndex).toBe(3);
  });

  it("keeps the tabindex the view set on a select it decorates", () => {
    load(`<select id="user_id" tabindex="3"></select>`);
    expect($("user_id").dataset.viewTabindex).toBe("3");
    expect(byId("user_id").tabIndex).toBe(3);
  });

  it("keeps the element after a copied select when it is not a picker", () => {
    load(
      `<select id="user_id" class="tomselected"></select><div id="next"></div>`,
    );
    expect($("next")).not.toBeNull();
    expect($("user_id").className).toBe("");
  });
});
