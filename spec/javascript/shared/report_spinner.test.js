// @vitest-environment happy-dom
import { beforeEach, describe, expect, it } from "vitest";

await import("../../../app/javascript/src/report_spinner.js");

const load = () => document.dispatchEvent(new Event("turbo:load"));
const $ = (id) => document.getElementById(id);

beforeEach(() => {
  document.body.innerHTML = "";
});

describe("report spinner", () => {
  it("shows the spinner when a report element outside a form starts a submit itself", () => {
    document.body.innerHTML = `<div class="repository_report" id="r"></div>
      <span class="spinner" style="display:none"></span>`;
    load();
    $("r").dispatchEvent(new Event("turbo:submit-start"));
    expect(document.querySelector(".spinner").style.display).toBe(
      "inline-block",
    );
  });
});
