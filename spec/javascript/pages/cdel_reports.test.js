// @vitest-environment happy-dom
import { describe, expect, it, vi } from "vitest";

await import("../../../app/javascript/entrypoints/cdel_reports.js");

const $ = (id) => document.getElementById(id);

const PAGE = `
  <form id="CSVDumpForm">
    <input type="radio" name="date_format" id="range" value="range" data-show="#dateRange" checked>
    <input type="radio" name="date_format" id="semester" value="semester" data-show="#dateSemester">
    <fieldset class="date-fieldset" id="dateRange"></fieldset>
    <fieldset class="date-fieldset" id="dateSemester" disabled hidden></fieldset>
  </form>`;

function choose(id) {
  $(id).checked = true;
  $(id).dispatchEvent(new Event("change"));
}

describe("CDEL report form", () => {
  it("shows and enables only the fieldset of the chosen date format", () => {
    const log = vi.spyOn(console, "log").mockImplementation(() => {});
    document.body.innerHTML = PAGE;
    document.dispatchEvent(new Event("turbo:load"));

    choose("semester");
    expect($("dateSemester").hidden).toBe(false);
    expect($("dateSemester").disabled).toBe(false);
    expect($("dateRange").hidden).toBe(true);
    expect($("dateRange").disabled).toBe(true);
    expect(log).toHaveBeenCalledWith("#dateSemester");

    choose("range");
    expect($("dateRange").hidden).toBe(false);
    expect($("dateRange").disabled).toBe(false);
    expect($("dateSemester").hidden).toBe(true);
    expect($("dateSemester").disabled).toBe(true);
  });

  it("leaves the fieldsets as rendered until a format is changed", () => {
    document.body.innerHTML = PAGE;
    document.dispatchEvent(new Event("turbo:load"));
    expect($("dateRange").hidden).toBe(false);
    expect($("dateSemester").hidden).toBe(true);
  });
});
