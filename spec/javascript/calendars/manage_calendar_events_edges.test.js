// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { EVENT_MODAL_HTML } from "./event_modal_fixture.js";

vi.mock("bootstrap", () => ({
  Modal: class {},
  Collapse: class {
    hide() {}
  },
}));

vi.mock("tom-select", () => ({
  default: class {
    sync() {}
    clearOptions() {}
    addOption() {}
    refreshOptions() {}
    destroy() {}
    setTextboxValue() {}
  },
}));

await import("../../../app/javascript/src/manage_calendar_events.js");

const $ = (id) => document.getElementById(id);
const fire = (el, type) => el.dispatchEvent(new Event(type));
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const answer = (body, init = {}) => ({
  ok: true,
  json: async () => body,
  ...init,
});

const staffList = [
  { id: 1, name: "Ada", color: "#ff0000", unavailableStarts: [] },
  { id: 2, name: "Bob", color: "#00ff00", unavailableStarts: [] },
];
const ranking = [staffList[1], staffList[0]];
const optionNames = () =>
  [...$("staff_select").options].map((o) => o.textContent);
const askedFor = () => new URL(fetch.mock.lastCall[0], "http://x").searchParams;

// The page with the dialog opened.
async function open() {
  $("staff_select").dataset.staff = JSON.stringify(staffList);
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => answer(ranking)),
  );
  document.dispatchEvent(new Event("turbo:load"));
  fire($("eventModal"), "show.bs.modal");
  await settle();
}

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date("2027-03-10T15:00:00Z"));
  document.body.innerHTML = EVENT_MODAL_HTML;
  $("addEventButton").disabled = true; // the page renders it disabled
});

afterEach(() => {
  vi.useRealTimers();
});

describe("a page without the event modal cached by Turbo", () => {
  it("leaves its add button and error box as they are", () => {
    document.body.innerHTML =
      '<button id="addEventButton"></button><div id="staff_load_error"></div>';

    document.dispatchEvent(new Event("turbo:before-cache"));

    expect($("addEventButton").disabled).toBe(false);
    expect($("staff_load_error").classList.contains("d-none")).toBe(false);
  });
});

describe("a ranking that fails after a later one was asked for", () => {
  it("keeps the later answer and shows no error", async () => {
    const consoleError = vi
      .spyOn(console, "error")
      .mockImplementation(() => {});
    await open();
    let failFirst;
    const first = new Promise((_resolve, reject) => (failFirst = reject));
    fetch
      .mockImplementationOnce(() => first)
      .mockImplementationOnce(async () => answer(ranking));
    $("start_time_field").value = "2027-03-17T14:00";
    $("end_time_field").value = "2027-03-17T14:30";
    fire($("end_time_field"), "change");
    fire($("end_time_field"), "change");
    await settle();
    failFirst(new Error("network"));
    await settle();

    expect(optionNames()).toEqual(["Bob", "Ada"]);
    expect($("staff_load_error").classList.contains("d-none")).toBe(true);
    expect($("staff_select").dataset.ranked).toBeDefined();
    expect(consoleError).toHaveBeenCalled();
  });
});

describe("changing the start of an entry that is not all day", () => {
  it("keeps the end, checks the range and asks for a ranking", async () => {
    await open();
    $("start_time_field").value = "2027-03-17T10:00";
    $("end_time_field").value = "2027-03-17T11:00";
    fire($("start_time_field"), "change");
    await settle();

    expect($("end_time_field").value).toBe("2027-03-17T11:00");
    expect($("end_time_field").disabled).toBe(false);
    expect($("time_error").classList.contains("d-none")).toBe(true);
    expect(askedFor().get("start")).toBe("2027-03-17T14:00:00.000Z");
    expect(askedFor().get("end")).toBe("2027-03-17T15:00:00.000Z");
  });

  it("disables saving for a start moved after the end, and asks for nothing", async () => {
    await open();
    fetch.mockClear();
    $("start_time_field").value = "2027-03-17T12:00";
    $("end_time_field").value = "2027-03-17T11:00";
    fire($("start_time_field"), "change");
    await settle();

    expect($("time_error").classList.contains("d-none")).toBe(false);
    expect($("save_button").disabled).toBe(true);
    expect(fetch).not.toHaveBeenCalled();
  });

  it("asks for a start in the hour the clocks skip with the offset from before the change, after its end", async () => {
    await open();
    $("start_time_field").value = "2027-03-14T02:30";
    $("end_time_field").value = "2027-03-14T03:00";
    fire($("start_time_field"), "change");
    await settle();

    expect($("save_button").disabled).toBe(false);
    expect(askedFor().get("start")).toBe("2027-03-14T07:30:00.000Z");
    expect(askedFor().get("end")).toBe("2027-03-14T07:00:00.000Z");
  });

  it("asks for the first 1:30 of the night the clocks go back", async () => {
    await open();
    $("start_time_field").value = "2027-11-07T01:30";
    $("end_time_field").value = "2027-11-07T02:00";
    fire($("start_time_field"), "change");
    await settle();

    expect(askedFor().get("start")).toBe("2027-11-07T05:30:00.000Z");
    expect(askedFor().get("end")).toBe("2027-11-07T07:00:00.000Z");
  });
});

describe("choosing weekly for a start on the day the clocks change", () => {
  it("ticks the Toronto weekday of the start", async () => {
    await open();
    $("start_time_field").value = "2027-11-07T23:30";
    $("end_time_field").value = "2027-11-08T00:30";
    $("recurrence_frequency").value = "WEEKLY";
    fire($("recurrence_frequency"), "change");

    const ticked = [...document.querySelectorAll(".dayCheckbox")]
      .filter((cb) => cb.checked)
      .map((cb) => cb.value);
    expect(ticked).toEqual(["SU"]);
  });
});
