// @vitest-environment happy-dom
import { describe, expect, it, vi } from "vitest";

// The controllers every page loads, as the application script imports them:
// the large libraries few pages use stay out until a page names a controller
// that needs them.
const { downloaded, built } = vi.hoisted(() => ({
  downloaded: new Set(),
  built: [],
}));
vi.mock("datatables.net-bs5", () => {
  downloaded.add("DataTables");
  return {
    default: Object.assign(
      function DataTable(el) {
        el.built = true;
        built.push(el);
        return { destroy() {} };
      },
      { ext: {}, isDataTable: (el) => Boolean(el.built) },
    ),
  };
});
vi.mock("@fullcalendar/core", () => {
  downloaded.add("FullCalendar");
  return { Calendar: class {} };
});
vi.mock("@hotwired/turbo-rails", () => ({
  Turbo: { cache: { exemptPageFromCache() {} } },
}));

document.body.innerHTML = `<div id="list"></div>`;
await import("../../../app/javascript/controllers/index.js");

const settle = async () => {
  await new Promise((resolve) => setTimeout(resolve, 0));
  await vi.dynamicImportSettled();
  await new Promise((resolve) => setTimeout(resolve, 0));
};

describe("controllers", () => {
  it("loads neither DataTables nor FullCalendar for a page that names no table or calendar controller", () => {
    expect([...downloaded]).toEqual([]);
  });

  it("loads the data table controller and builds its table once a page names it", async () => {
    document.getElementById("list").innerHTML =
      '<div data-controller="datatable"><table data-datatable-target="table"></table></div>';
    await settle();

    expect([...downloaded]).toEqual(["DataTables"]);
    expect(built).toEqual([document.querySelector("table")]);
  });
});
