// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

import TableScrollController from "../../../app/javascript/controllers/table_scroll_controller.js";

const observers = [];
class FakeResizeObserver {
  constructor(callback) {
    this.callback = callback;
    this.observed = [];
    observers.push(this);
  }
  observe(el) {
    this.observed.push(el);
  }
  disconnect() {
    this.observed = [];
  }
}

// happy-dom lays nothing out, so each box is given its widths.
function widths(el, scroll, client) {
  Object.defineProperty(el, "scrollWidth", {
    value: scroll,
    configurable: true,
  });
  Object.defineProperty(el, "clientWidth", {
    value: client,
    configurable: true,
  });
}

const attributes = (el) =>
  ["tabindex", "role", "aria-label"].map((name) => el.getAttribute(name));

describe("table-scroll", () => {
  let application;
  let box;

  async function start(inner = "<table></table>") {
    document.body.innerHTML = `<div style="overflow-x: auto" data-controller="table-scroll"
      data-table-scroll-name-value="Members">${inner}</div>`;
    box = document.querySelector("[data-controller]");
    application = Application.start();
    application.register("table-scroll", TableScrollController);
    await vi.waitFor(() => expect(observers).toHaveLength(1));
  }

  const resize = () => observers[0].callback();

  beforeEach(() => {
    observers.length = 0;
    vi.stubGlobal("ResizeObserver", FakeResizeObserver);
  });

  afterEach(() => {
    application.stop();
    document.body.innerHTML = "";
  });

  it("watches its box and its table", async () => {
    await start();

    expect(observers[0].observed).toEqual([box, box.querySelector("table")]);
  });

  it("makes a box that scrolls a named region the keyboard reaches", async () => {
    await start();
    widths(box, 600, 300);
    resize();

    expect(attributes(box)).toEqual(["0", "region", "Members"]);
    box.focus();
    expect(document.activeElement).toBe(box);
  });

  it("adds nothing to a box that does not scroll, and takes it back", async () => {
    await start();
    widths(box, 300, 300);
    resize();
    expect(attributes(box)).toEqual([null, null, null]);

    widths(box, 600, 300);
    resize();
    widths(box, 300, 300);
    resize();
    expect(attributes(box)).toEqual([null, null, null]);
  });

  it("adds nothing to a wide table that is left to overflow", async () => {
    await start();
    box.style.overflowX = "visible";
    widths(box, 600, 300);
    resize();

    expect(attributes(box)).toEqual([null, null, null]);
  });

  it("marks the cell DataTables puts the table in, not the whole box", async () => {
    await start();
    widths(box, 600, 300);
    resize();

    box.innerHTML = `<div class="dt-container"><div class="dt-layout-table">
      <div style="overflow-x: auto" id="cell"></div></div></div>`;
    const cell = box.querySelector("#cell");
    cell.append(document.createElement("table"));
    widths(cell, 600, 300);
    resize();

    expect(attributes(box)).toEqual([null, null, null]);
    expect(attributes(cell)).toEqual(["0", "region", "Members"]);
  });

  it("removes what it added when it leaves the page", async () => {
    await start();
    widths(box, 600, 300);
    resize();
    box.removeAttribute("data-controller");

    await vi.waitFor(() => expect(attributes(box)).toEqual([null, null, null]));
    expect(observers[0].observed).toEqual([]);
  });
});
