// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

const { built, exemptPageFromCache, downloaded } = vi.hoisted(() => ({
  built: [],
  exemptPageFromCache: vi.fn(),
  downloaded: { dataTables: false },
}));
vi.mock("@hotwired/turbo-rails", () => ({
  Turbo: { cache: { exemptPageFromCache } },
}));
vi.mock("datatables.net-bs5", () => {
  downloaded.dataTables = true;
  return {
    default: Object.assign(
      function DataTable(el, options) {
        el.built = true;
        built.push({ el, options });
      },
      { ext: {}, isDataTable: (el) => Boolean(el.built) },
    ),
  };
});
vi.mock("datatables.net-bs5/css/dataTables.bootstrap5.min.css", () => ({}));

await import("../../../app/javascript/src/tabledata.js");

async function load(html) {
  document.body.innerHTML = html;
  document.dispatchEvent(new Event("turbo:load"));
  await vi.dynamicImportSettled();
}

beforeEach(() => {
  built.length = 0;
  exemptPageFromCache.mockClear();
});

describe("tabledata", () => {
  it("downloads nothing for a page without a marked table", async () => {
    await load("<table></table>");
    expect(downloaded.dataTables).toBe(false);
    expect(exemptPageFromCache).not.toHaveBeenCalled();
    expect(built).toEqual([]);
  });

  it("builds a table for each marked table on the page", async () => {
    await load('<table id="a" data-datatable></table><table id="b"></table>');
    expect(built.map(({ el }) => el.id)).toEqual(["a"]);
  });

  it("keeps no Turbo copy of a page with such a table", async () => {
    await load("<table data-datatable></table>");
    expect(exemptPageFromCache).toHaveBeenCalledTimes(1);
  });

  it("leaves a table already built as it is", async () => {
    await load('<table id="a" data-datatable></table>');
    document.dispatchEvent(new Event("turbo:load"));
    await vi.dynamicImportSettled();
    expect(built).toHaveLength(1);
  });

  it("builds no table that left the page before DataTables arrived", async () => {
    document.body.innerHTML = '<table id="a" data-datatable></table>';
    document.dispatchEvent(new Event("turbo:load"));
    document.body.innerHTML = "";
    await vi.dynamicImportSettled();
    expect(built).toEqual([]);
  });
});
