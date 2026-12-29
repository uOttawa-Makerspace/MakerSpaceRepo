// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { EVENT_MODAL_HTML } from "./event_modal_fixture.js";

const shown = [];
vi.mock("bootstrap", () => ({
  Modal: class {
    static getOrCreateInstance(el) {
      return new this(el);
    }
    constructor(el) {
      this.el = el;
    }
    show() {
      shown.push(this.el.id);
    }
  },
}));

const { eventClick } =
  await import("../../../app/javascript/src/calendar_helper.js");

const $ = (id) => document.getElementById(id);

// A FullCalendar EventImpl reduced to what eventClick reads.
function fcEvent({ props = {}, def = {}, ...rest } = {}) {
  return {
    id: "event-12",
    allDay: false,
    startStr: "2027-03-17T10:00:00-04:00",
    endStr: "2027-03-17T11:30:00-04:00",
    end: new Date("2027-03-17T11:30:00-04:00"),
    _def: {
      title: "✎ Team sync",
      extendedProps: { eventType: "meeting", ...props },
      ...def,
    },
    ...rest,
  };
}

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date("2027-03-10T15:00:00Z"));
  document.body.innerHTML = EVENT_MODAL_HTML;
  $("eventModal").dataset.ready = "true";
  shown.length = 0;
});

afterEach(() => {
  vi.useRealTimers();
});

describe("opening an event whose label is only the pencil mark", () => {
  it("leaves the title empty", () => {
    eventClick(fcEvent({ def: { title: " ✎ " } }));
    expect($("title").value).toBe("");
    expect(shown).toEqual(["eventModal"]);
  });
});

describe("opening a training without its training, language or course", () => {
  it("shows the training fields with nothing chosen", () => {
    $("training_select").value = "3";
    $("language_select").value = "en";
    $("course_select").value = "9";

    eventClick(fcEvent({ props: { eventType: "training" } }));

    expect($("training-fields").style.display).toBe("block");
    expect($("training_select").value).toBe("");
    expect($("language_select").value).toBe("");
    expect($("course_select").value).toBe("");
  });
});

describe("opening a series with a weekday written with an ordinal", () => {
  it("stops with an error before the dialog opens", () => {
    const open = () =>
      eventClick(
        fcEvent({
          id: "31@1805202000",
          props: {
            eventType: "unavailability",
            recordId: 31,
            occurrenceStart: "2027-03-17T14:00:00Z",
            series: { frequency: "MONTHLY", weekdays: ["1MO"], until: null },
            userId: 4,
          },
        }),
      );

    expect(open).toThrow(TypeError);
    expect($("recurrence_options").style.display).toBe("none");
    expect(shown).toEqual([]);
  });
});

describe("opening an event across the clock changes", () => {
  it("shows the second 1:30 of the night the clocks go back at its wall time and deletes it by its own instant", () => {
    eventClick(
      fcEvent({
        startStr: "2027-11-07T01:30:00-05:00",
        endStr: "2027-11-07T02:30:00-05:00",
        end: new Date("2027-11-07T02:30:00-05:00"),
      }),
    );
    expect($("start_time_field").value).toBe("2027-11-07T01:30");
    expect($("end_time_field").value).toBe("2027-11-07T02:30");
    expect(document.querySelector(".delete_start_date").value).toBe(
      "2027-11-07T06:30:00.000Z",
    );
  });

  it("writes the repeat rule of a series starting on the morning the clocks go forward in Toronto time", () => {
    eventClick(
      fcEvent({
        startStr: "2027-03-14T03:30:00-04:00",
        endStr: "2027-03-14T04:30:00-04:00",
        end: new Date("2027-03-14T04:30:00-04:00"),
        props: {
          eventType: "unavailability",
          recordId: 8,
          occurrenceStart: "2027-03-14T07:30:00Z",
          series: { frequency: "DAILY", weekdays: [], until: "2027-11-07" },
          userId: 4,
        },
      }),
    );
    expect($("start_time_field").value).toBe("2027-03-14T03:30");
    expect($("weekly_options").style.display).toBe("none");
    expect($("recurrence_rule_field").value).toBe(
      "DTSTART;TZID=America/Toronto:20270314T033000\nRRULE:FREQ=DAILY;UNTIL=20271108T045959Z",
    );
  });
});
