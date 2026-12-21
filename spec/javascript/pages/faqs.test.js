// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";

const sortables = [];
vi.mock("sortablejs", () => ({
  default: class {
    constructor(el, options) {
      this.el = el;
      this.options = options;
      this.destroy = vi.fn();
      sortables.push(this);
    }
  },
}));

const $ = (id) => document.getElementById(id);

// The page script is imported afresh over each page; the listeners it adds to
// the document are removed afterwards.
const documentListeners = [];
async function load(html) {
  document.head.innerHTML = '<meta name="csrf-token" content="tok">';
  document.body.innerHTML = html;
  sortables.length = 0;
  vi.resetModules();
  const listen = vi.spyOn(document, "addEventListener");
  await import("../../../app/javascript/entrypoints/faqs.js");
  documentListeners.push(...listen.mock.calls.map(([type, fn]) => [type, fn]));
  listen.mockRestore();
  document.dispatchEvent(new Event("turbo:load"));
}

afterEach(() => {
  for (const [type, fn] of documentListeners.splice(0)) {
    document.removeEventListener(type, fn);
  }
});

const PAGE = `
  <input type="checkbox" id="reorderSwitch">
  <div id="faqAccordion"><div data-faq-id="2"></div><div data-faq-id="1"></div></div>`;

function flip(checked) {
  $("reorderSwitch").checked = checked;
  $("reorderSwitch").dispatchEvent(new Event("change"));
}

describe("FAQ reorder switch", () => {
  it("makes the list sortable while the switch is on", async () => {
    await load(PAGE);
    expect(sortables).toHaveLength(0);
    flip(true);
    expect($("faqAccordion").classList.contains("sortEnable")).toBe(true);
    expect(sortables).toHaveLength(1);
    expect(sortables[0].el).toBe($("faqAccordion"));
    expect(sortables[0].options).toMatchObject({
      animation: 150,
      swapThreshold: 0.4,
      ghostClass: "bg-info-subtle",
    });
  });

  it("saves the new order of the FAQ ids after a sort", async () => {
    const fetchMock = vi.fn(async () => new Response("{}", { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    await load(PAGE);
    flip(true);
    sortables[0].options.onSort({ to: $("faqAccordion") });
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("/faq/reorder");
    expect(init.method).toBe("PUT");
    expect(init.headers).toMatchObject({
      Accept: "application/json",
      "Content-Type": "application/json",
      "X-CSRF-Token": "tok",
    });
    expect(JSON.parse(init.body)).toEqual({ data: ["2", "1"], format: "json" });
  });

  it("stops sorting when the switch is turned off", async () => {
    await load(PAGE);
    flip(true);
    flip(false);
    expect(sortables[0].destroy).toHaveBeenCalledTimes(1);
    expect($("faqAccordion").classList.contains("sortEnable")).toBe(false);
  });

  it("turns off a switch that was never on without a sortable to remove", async () => {
    await load(
      PAGE.replace('id="faqAccordion"', 'id="faqAccordion" class="sortEnable"'),
    );
    flip(false);
    expect(sortables).toHaveLength(0);
    expect($("faqAccordion").classList.contains("sortEnable")).toBe(false);
  });

  it("does nothing on a page without the switch (not an admin)", async () => {
    await load('<div id="faqAccordion"></div>');
    expect(sortables).toHaveLength(0);
    expect($("faqAccordion").className).toBe("");
  });
});
