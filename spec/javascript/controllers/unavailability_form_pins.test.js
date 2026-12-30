// @vitest-environment happy-dom
// The unavailability dialog around the Toronto clock changes of 2027
// (forward on Sunday 14 March, back on Sunday 7 November), with the browser
// clock in Toronto and the time frozen.
import {
  afterAll,
  afterEach,
  beforeAll,
  beforeEach,
  describe,
  expect,
  it,
  vi,
} from "vitest";
import { Application } from "@hotwired/stimulus";
import { UNAVAILABILITY_MODAL_HTML } from "../calendars/event_modal_fixture.js";

vi.mock("bootstrap", () => ({
  Modal: class {
    static getOrCreateInstance() {
      return { show() {} };
    }
  },
  Collapse: class {
    hide() {}
  },
}));

const { default: UnavailabilityForm } =
  await import("../../../app/javascript/controllers/unavailability_form_controller.js");

const $ = (id) => document.getElementById(id);
const fire = (el, type, init) => el.dispatchEvent(new Event(type, init));
const submit = () => fire($("unavailForm"), "submit", { cancelable: true });
const ticked = () =>
  [...document.querySelectorAll(".dayCheckbox")]
    .filter((box) => box.checked)
    .map((box) => box.value);

function chooseFrequency(value) {
  $("recurrence_frequency").value = value;
  fire($("recurrence_frequency"), "change");
}

let application;
const controller = () =>
  application.getControllerForElementAndIdentifier(
    $("unavailabilityModal"),
    "unavailability-form",
  );

const originalZone = process.env.TZ;
beforeAll(() => {
  process.env.TZ = "America/Toronto";
});
afterAll(() => {
  if (originalZone === undefined) delete process.env.TZ;
  else process.env.TZ = originalZone;
});

beforeEach(async () => {
  vi.useFakeTimers({ toFake: ["Date"] });
  // Saturday 13 March 2027, 22:10 in Toronto
  vi.setSystemTime(new Date("2027-03-14T03:10:00Z"));
  document.body.innerHTML = UNAVAILABILITY_MODAL_HTML;
  application = Application.start();
  application.register("unavailability-form", UnavailabilityForm);
  await new Promise((resolve) => setTimeout(resolve, 0));
});

afterEach(() => {
  application.stop();
  document.body.innerHTML = "";
  vi.useRealTimers();
});

describe("weekly repeat", () => {
  it("ticks the Toronto weekday of a start late on the evening before the clocks go forward", () => {
    $("start_time_field").value = "2027-03-13T23:30";
    chooseFrequency("WEEKLY");
    expect(ticked()).toEqual(["SA"]);
  });

  it("ticks Sunday for a start in the hour the clocks go back", () => {
    $("start_time_field").value = "2027-11-07T01:30";
    chooseFrequency("WEEKLY");
    expect(ticked()).toEqual(["SU"]);
  });

  it("ticks the weekday of now when the start field holds no time", () => {
    $("start_time_field").value = "not a time";
    expect($("start_time_field").value).toBe("");
    chooseFrequency("WEEKLY");
    expect(ticked()).toEqual(["SA"]);
  });

  it("replaces the ticked days with the weekday of the start when weekly is chosen again", () => {
    $("start_time_field").value = "2027-03-14T00:30";
    chooseFrequency("WEEKLY");
    $("day_MO").checked = true;
    $("day_FR").checked = true;
    chooseFrequency("WEEKLY");
    expect(ticked()).toEqual(["SU"]);
  });

  it("clears the ticked days and hides the weekly options for monthly", () => {
    $("start_time_field").value = "2027-03-14T00:30";
    chooseFrequency("WEEKLY");
    $("day_MO").checked = true;
    $("day_freq_error").classList.remove("d-none");
    chooseFrequency("MONTHLY");
    expect(ticked()).toEqual([]);
    expect($("recurrence_options").style.display).toBe("block");
    expect($("weekly_options").style.display).toBe("none");
    expect($("day_freq_error").classList.contains("d-none")).toBe(true);
  });

  it("moves the ticked day with an all-day start on the day the clocks go back", () => {
    $("start_time_field").value = "2027-11-06T15:00";
    chooseFrequency("WEEKLY");
    $("day_TU").checked = true;
    $("all_day_checkbox").checked = true;
    fire($("all_day_checkbox"), "change");
    $("start_time_field").value = "2027-11-07T09:00";
    fire($("start_time_field"), "change");
    expect($("start_time_field").value).toBe("2027-11-07T00:00");
    expect($("end_time_field").value).toBe("2027-11-08T00:00");
    expect(ticked()).toEqual(["SU"]);
  });

  it("leaves the ticked days alone when an all-day start changes and the entry is not weekly", () => {
    $("day_TU").checked = true;
    $("all_day_checkbox").checked = true;
    $("start_time_field").value = "2027-11-07T09:00";
    fire($("start_time_field"), "change");
    expect(ticked()).toEqual(["TU"]);
  });
});

describe("the stored rule", () => {
  it("repeats daily from the wall time the clocks skip, written as the time it stands for", () => {
    $("start_time_field").value = "2027-03-14T02:30";
    $("end_time_field").value = "2027-03-14T04:00";
    chooseFrequency("DAILY");
    submit();
    expect($("recurrence_rule_field").value).toBe(
      "DTSTART;TZID=America/Toronto:20270314T033000\nRRULE:FREQ=DAILY",
    );
  });

  it("repeats monthly from the first 1:30 of the night the clocks go back, until the end of the Toronto day the clocks next go forward", () => {
    $("start_time_field").value = "2027-11-07T01:30";
    $("end_time_field").value = "2027-11-07T03:00";
    chooseFrequency("MONTHLY");
    $("recurrence_until").value = "2028-03-12";
    submit();
    expect($("recurrence_rule_field").value).toBe(
      "DTSTART;TZID=America/Toronto:20271107T013000\nRRULE:FREQ=MONTHLY;UNTIL=20280313T035959Z",
    );
    expect($("utc_start_time").value).toBe("2027-11-07T05:30:00.000Z");
    expect($("utc_end_time").value).toBe("2027-11-07T08:00:00.000Z");
  });

  it("writes no rule once the repeat is turned off again", () => {
    $("start_time_field").value = "2027-03-14T09:00";
    chooseFrequency("DAILY");
    submit();
    chooseFrequency("");
    submit();
    expect($("recurrence_rule_field").value).toBe("");
  });
});

describe("editing an entry", () => {
  const entry = (overrides) => ({
    id: "31",
    allDay: false,
    startStr: "2027-03-14T01:00:00-05:00",
    endStr: "2027-03-14T03:30:00-04:00",
    title: "Lecture",
    description: "Calculus",
    occurrenceStart: "2027-03-14T06:00:00Z",
    series: null,
    ...overrides,
  });

  it("fills a timed entry across the clock change at its Toronto wall times", () => {
    controller().openForEdit(entry());
    expect($("start_time_field").value).toBe("2027-03-14T01:00");
    expect($("end_time_field").value).toBe("2027-03-14T03:30");
    expect($("all_day_checkbox").checked).toBe(false);
    expect($("end_time_field").disabled).toBe(false);
  });

  it("fills an all-day entry on the day the clocks go back as that whole day", () => {
    controller().openForEdit(
      entry({ allDay: true, startStr: "2027-11-07", endStr: "2027-11-08" }),
    );
    expect($("all_day_checkbox").checked).toBe(true);
    expect($("start_time_field").value).toBe("2027-11-07T00:00");
    expect($("end_time_field").value).toBe("2027-11-08T00:00");
    expect($("end_time_field").disabled).toBe(true);
    submit();
    expect($("utc_start_time").value).toBe("2027-11-07T04:00:00.000Z");
    expect($("utc_end_time").value).toBe("2027-11-08T05:00:00.000Z");
  });

  it("shows only the repeating delete choices of a series and leaves the single one as it was", () => {
    const series = { frequency: "DAILY", weekdays: [], until: null };
    controller().openForEdit(entry({ series }));
    expect($("delete_forms").style.display).toBe("flex");
    expect($("delete_single_form").style.display).toBe("");
    expect($("delete_following_form").style.display).toBe("block");
    expect($("delete_all_form").style.display).toBe("block");
    expect($("weekly_options").style.display).toBe("none");
    expect($("recurrence_until").value).toBe("");
    expect(ticked()).toEqual([]);
  });

  it("offers only the whole series beside this one when the repeat cannot be read", () => {
    controller().openForEdit(entry({ unreadableSeries: true }));
    expect($("delete_all_form").style.display).toBe("block");
    expect($("delete_following_form").style.display).toBe("none");
    expect($("update_dropdown").style.display).toBe("none");
  });

  it("puts the save button back below the form when a single entry is opened after a series", () => {
    const series = { frequency: "DAILY", weekdays: [], until: null };
    controller().openForEdit(entry({ series }));
    controller().openForEdit(entry());
    expect($("modal_buttons").contains($("save_button"))).toBe(true);
    expect($("update_dropdown_items").contains($("save_button"))).toBe(false);
    expect($("update_dropdown").style.display).toBe("none");
    expect($("delete_following_form").style.display).toBe("none");
  });
});

describe("opening", () => {
  it("proposes the next whole Toronto hour, for one hour, on the evening before the clocks go forward", () => {
    fire($("unavailabilityModal"), "show.bs.modal");
    expect($("start_time_field").value).toBe("2027-03-13T23:00");
    expect($("end_time_field").value).toBe("2027-03-14T00:00");
  });

  it("ends a slot one hour after its start when all-day is cleared on the night the clocks go back", () => {
    $("start_time_field").value = "2027-11-07T00:00";
    $("end_time_field").disabled = true;
    fire($("all_day_checkbox"), "change");
    expect($("end_time_field").value).toBe("2027-11-07T01:00");
    expect($("end_time_field").disabled).toBe(false);
  });
});
