// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

const { tables, exemptPageFromCache } = vi.hoisted(() => ({
  tables: [],
  exemptPageFromCache: vi.fn(),
}));
vi.mock("@hotwired/turbo-rails", () => ({
  Turbo: { cache: { exemptPageFromCache } },
}));
vi.mock("datatables.net-bs5", () => ({
  default: Object.assign(
    function DataTable(el, options) {
      const table = { el, options, destroyed: false };
      table.destroy = () => {
        table.destroyed = true;
        el.built = false;
      };
      el.built = true;
      tables.push(table);
      return table;
    },
    { ext: {}, isDataTable: (el) => Boolean(el.built) },
  ),
}));
vi.mock("datatables.net-bs5/css/dataTables.bootstrap5.min.css", () => ({}));

const { default: Datatable } =
  await import("../../../app/javascript/controllers/datatable_controller.js");

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

async function mount(html) {
  document.body.innerHTML = html;
  application = Application.start();
  application.register("datatable", Datatable);
  await settle();
}

const markup = (id) =>
  `<div id="${id}" data-controller="datatable"><table data-datatable-target="table"></table></div>`;

afterEach(() => {
  application.stop();
  document.body.innerHTML = "";
  tables.length = 0;
  exemptPageFromCache.mockClear();
});

describe("datatable", () => {
  it("builds the table when its element connects and keeps no Turbo copy of the page", async () => {
    await mount(markup("live"));

    expect(tables.map(({ el }) => el)).toEqual([
      document.querySelector("#live table"),
    ]);
    expect(exemptPageFromCache).toHaveBeenCalledTimes(1);
  });

  it("destroys the old table and builds the new one when a stream replaces its element", async () => {
    await mount(markup("live"));
    const [old] = tables;

    document.getElementById("live").outerHTML = markup("live");
    await settle();

    expect(old.destroyed).toBe(true);
    expect(tables).toHaveLength(2);
    expect(tables[1].el).toBe(document.querySelector("#live table"));
    expect(tables[1].destroyed).toBe(false);
  });

  it("leaves a table built by someone else as it is", async () => {
    document.body.innerHTML = markup("live");
    document.querySelector("#live table").built = true;
    application = Application.start();
    application.register("datatable", Datatable);
    await settle();

    document.getElementById("live").remove();
    await settle();

    expect(tables).toEqual([]);
  });
});
