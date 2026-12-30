// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application, Controller } from "@hotwired/stimulus";

import { textsAttribute } from "../calendars/calendar_texts_fixture.js";
import {
  answer,
  askWeek,
  delivered,
  holdRequests,
} from "../calendars/feed_requests.js";

const created = [];
vi.mock("@fullcalendar/core", () => ({
  Calendar: class {
    constructor(el, options) {
      this.options = options;
      this.rendered = false;
      this.destroyed = false;
      created.push(this);
    }
    render() {
      this.rendered = true;
    }
    destroy() {
      this.destroyed = true;
    }
    refetchEvents() {
      this.refetched = true;
    }
  },
}));
vi.mock("@fullcalendar/daygrid", () => ({ default: {} }));
vi.mock("@fullcalendar/timegrid", () => ({ default: {} }));
vi.mock("@fullcalendar/interaction", () => ({ default: {} }));

const closeSaved = vi.fn();
vi.mock("../../../app/javascript/src/calendar_dialog.js", () => ({
  closeSaved,
}));

const accessible = vi.fn();
vi.mock("../../../app/javascript/src/calendar_accessibility.js", () => ({
  makeCalendarAccessible: accessible,
}));
const details = { show: vi.fn() };
const form = {
  openForAdd: vi.fn(),
  openForEdit: vi.fn(),
  openForRange: vi.fn(),
};

const { default: CalendarSaved } =
  await import("../../../app/javascript/controllers/calendar_saved_controller.js");
const { default: UnavailabilitiesCalendar } =
  await import("../../../app/javascript/controllers/unavailabilities_calendar_controller.js");

const PAGE = `
<div data-controller="unavailabilities-calendar" data-unavailabilities-calendar-feed-url-value="/staff/unavailabilities/json" data-unavailabilities-calendar-failure-template-value="{host} could not be loaded" data-unavailabilities-calendar-unknown-host-value="a linked calendar" data-unavailabilities-calendar-unavailability-form-outlet="#modal" data-unavailabilities-calendar-imported-event-details-outlet="#details">
  <div id="calendar_container" data-unavailabilities-calendar-target="container" hidden>
    <button id="addUnavailabilityButton" data-action="click->unavailabilities-calendar#addUnavailability"></button>
    <div id="calendar" data-unavailabilities-calendar-target="calendar" ${textsAttribute()}><p id="stale">old</p></div>
  </div>
  <div id="spinner_container" data-unavailabilities-calendar-target="spinner"></div>
  <div id="failures" data-unavailabilities-calendar-target="failures" hidden></div>
  <div data-unavailabilities-calendar-target="loading" hidden></div>
</div>
<div id="modal" data-controller="unavailability-form"></div>
<div id="details" data-controller="imported-event-details"></div>`;

class FakeForm extends Controller {
  openForAdd(options) {
    form.openForAdd(options);
  }
  openForEdit(event) {
    form.openForEdit(event);
  }
  openForRange(range) {
    form.openForRange(range);
  }
}

class FakeDetails extends Controller {
  show(event, returnFocusTo) {
    details.show(event, returnFocusTo);
  }
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
let application;

// One application at a time: an application left running keeps watching the
// document and would connect a second controller in the next example.
async function boot(html = PAGE) {
  application?.stop();
  document.body.innerHTML = html;
  created.length = 0;
  application = Application.start();
  application.register("unavailability-form", FakeForm);
  application.register("imported-event-details", FakeDetails);
  application.register("unavailabilities-calendar", UnavailabilitiesCalendar);
  application.register("calendar-saved", CalendarSaved);
  await settle();
  return created[0];
}

beforeEach(() => {
  window.history.replaceState(null, "", "/");
});

afterEach(() => {
  vi.unstubAllGlobals();
  application?.stop();
  document.body.innerHTML = "";
});

describe("staff unavailabilities calendar", () => {
  it("lists an absence as away, with its title, to be opened", async () => {
    await boot();
    const controller = application.getControllerForElementAndIdentifier(
      document.querySelector('[data-controller~="unavailabilities-calendar"]'),
      "unavailabilities-calendar",
    );

    expect(controller.listEntry({ title: "Class" })).toEqual({
      title: controller.texts.awayEntry,
      detail: "Class",
      opens: true,
    });
    expect(controller.formElement()).toBe(
      controller.unavailabilityFormOutlet.element,
    );
  });

  it("offers the head's button once the form it opens is there", async () => {
    await boot(
      PAGE.replace(
        '<div id="calendar_container"',
        '<button data-calendar-phone-action disabled></button><div id="calendar_container"',
      ),
    );
    const action = document.querySelector("[data-calendar-phone-action]");
    expect(action.disabled).toBe(false);

    document.getElementById("modal").remove();
    await settle();
    expect(action.disabled).toBe(true);
  });

  it("does nothing on a page without its element", async () => {
    await boot('<div id="calendar"></div>');
    document.dispatchEvent(new Event("turbo:load"));
    expect(created).toHaveLength(0);
  });

  it("draws once, clears markup left by a cached page, and shows the calendar", async () => {
    const cal = await boot();
    expect(created).toHaveLength(1);
    expect(document.getElementById("stale")).toBeNull();
    document.dispatchEvent(new Event("turbo:load"));
    expect(created).toHaveLength(1);
    const requests = holdRequests();
    askWeek(cal);
    expect(requests).toHaveLength(1);
    expect(fetch).toHaveBeenCalledWith(
      "/staff/unavailabilities/json?start=2027-03-14&end=2027-03-14%2B7",
      { headers: { Accept: "application/json" } },
    );
    expect(cal.rendered).toBe(true);
    expect(document.getElementById("calendar_container").hidden).toBe(false);
    expect(document.getElementById("spinner_container").hidden).toBe(true);
  });

  it("closes the dialog and fetches the entries again when it saved", async () => {
    const cal = await boot();
    document.body.insertAdjacentHTML(
      "beforeend",
      `<span data-controller="calendar-saved" data-calendar-saved-unavailabilities-calendar-outlet="[data-controller~=unavailabilities-calendar]"></span>`,
    );
    await settle();
    expect(closeSaved).toHaveBeenCalledWith(document.getElementById("modal"));
    expect(cal.refetched).toBe(true);
  });

  it("asks the server again for the week shown after a save", async () => {
    const cal = await boot();
    const requests = holdRequests();
    const before = askWeek(cal);
    requests[0](answer([{ id: "old" }]));
    expect((await before).rows).toEqual([{ id: "old" }]);

    application
      .getControllerForElementAndIdentifier(
        document.querySelector("[data-controller]"),
        "unavailabilities-calendar",
      )
      .saved();
    const after = askWeek(cal);
    requests[1](answer([{ id: "old" }, { id: "new" }]));

    expect((await after).rows).toEqual([{ id: "old" }, { id: "new" }]);
  });

  it("destroys the calendar when the element leaves the page", async () => {
    const cal = await boot();
    document.body.innerHTML = "";
    await settle();
    expect(cal.destroyed).toBe(true);
  });

  it("opens the dialog in add mode when the add button is clicked", async () => {
    form.openForAdd.mockClear();
    await boot();
    document.getElementById("addUnavailabilityButton").click();
    expect(form.openForAdd).toHaveBeenCalledTimes(1);
    expect(form.openForAdd).toHaveBeenCalledWith({
      returnFocusTo: document.getElementById("addUnavailabilityButton"),
    });
  });

  it("opens the unavailability dialog for a clicked event and a selected range", async () => {
    const cal = await boot();
    const own = {
      id: "e",
      title: "Lecture",
      allDay: false,
      startStr: "s",
      endStr: "t",
      extendedProps: {
        eventType: "unavailability",
        description: "d",
        recordId: 7,
        occurrenceStart: "o",
        series: null,
      },
    };
    cal.options.eventClick({ event: own });
    cal.options.select({ startStr: "s", endStr: "t" });
    expect(form.openForEdit).toHaveBeenCalledWith({
      id: 7,
      title: "Lecture",
      description: "d",
      allDay: false,
      startStr: "s",
      endStr: "t",
      occurrenceStart: "o",
      series: null,
    });
    expect(form.openForRange).toHaveBeenCalledWith({ start: "s", end: "t" });
  });

  it("shows the read-only details, not the edit dialog, for an event imported from a calendar feed", async () => {
    form.openForEdit.mockClear();
    details.show.mockClear();
    const cal = await boot();
    const imported = { id: "a/../b?x#y", extendedProps: { name: "Feed" } };
    const el = document.createElement("a");
    cal.options.eventClick({ event: imported, el });
    expect(form.openForEdit).not.toHaveBeenCalled();
    expect(details.show).toHaveBeenCalledWith(imported, el);
  });

  it("does not show the imported details for the staff member's own event", async () => {
    details.show.mockClear();
    const cal = await boot();
    cal.options.eventClick({
      event: { id: "e", extendedProps: { eventType: "unavailability" } },
    });
    expect(details.show).not.toHaveBeenCalled();
  });

  describe("linked calendars that could not be loaded", () => {
    const failures = () => document.getElementById("failures");
    const lines = () => [...failures().children].map((c) => c.textContent);
    const named = (value) => ({
      headers: value ? { "X-Failed-Calendars": JSON.stringify(value) } : {},
    });
    let week = 0;

    // Loads another week, answered with these rows and this header.
    async function load(cal, options, rows = []) {
      const requests = holdRequests();
      const asked = askWeek(cal, `week-${(week += 1)}`);
      requests[0](answer(rows, options));
      return asked;
    }

    it("names each failed host as text and shows the area", async () => {
      const cal = await boot();
      const loaded = await load(cal, named(["a.example", "<b>b</b>.example"]), [
        { id: "e" },
      ]);
      expect(loaded.rows).toEqual([{ id: "e" }]);
      expect(failures().hidden).toBe(false);
      expect(lines()).toEqual([
        "a.example could not be loaded",
        "<b>b</b>.example could not be loaded",
      ]);
      expect(failures().querySelector("b")).toBeNull();
    });

    it("names a link whose host could not be read as a linked calendar", async () => {
      const cal = await boot();
      await load(cal, named([null]));
      expect(failures().textContent).toBe(
        "a linked calendar could not be loaded",
      );
    });

    it("replaces earlier lines with one message when the feed itself fails", async () => {
      const cal = await boot();
      await load(cal, named(["a.example"]));
      await load(cal, { status: 500 });
      expect(failures().hidden).toBe(false);
      expect(lines()).toEqual([
        "Your calendar could not be loaded. Try reloading the page.",
      ]);
    });

    it("lists nothing, and keeps the events, when the header is malformed or not a list", async () => {
      const cal = await boot();
      const events = [{ id: "e" }];
      for (const raw of ["not json", '{"a":1}', '"host"', "[1]", '["a",{}]']) {
        const headers = { "X-Failed-Calendars": raw };
        expect((await load(cal, { headers }, events)).rows).toEqual(events);
        expect(failures().hidden).toBe(true);
        expect(failures().children).toHaveLength(0);
      }
    });

    it("shows a host with replacement patterns exactly as it is", async () => {
      const cal = await boot();
      await load(cal, named(["a$&b$1.example"]));
      expect(failures().textContent).toBe("a$&b$1.example could not be loaded");
    });

    it("clears the names again when every calendar loads", async () => {
      const cal = await boot();
      await load(cal, named(["a.example"]));
      await load(cal, named(null));
      expect(failures().hidden).toBe(true);
      expect(failures().children).toHaveLength(0);
    });

    it("says nothing of a failure of a week no longer shown", async () => {
      const cal = await boot();
      const requests = holdRequests();
      askWeek(cal, "2027-03-14");
      const shown = askWeek(cal, "2027-03-21");

      requests[1](answer([]));
      await shown;
      requests[0](answer([], { status: 500 }));
      await delivered();

      expect(failures().hidden).toBe(true);
    });

    it("keeps the line of the week shown when an earlier week answers late", async () => {
      const cal = await boot();
      const requests = holdRequests();
      askWeek(cal, "2027-03-14");
      const shown = askWeek(cal, "2027-03-21");

      requests[1](answer([], { status: 500 }));
      await shown;
      requests[0](answer([], named(["a.example"])));
      await delivered();

      expect(lines()).toEqual([
        "Your calendar could not be loaded. Try reloading the page.",
      ]);
    });
  });

  it("makes the calendar accessible whenever a view is mounted", async () => {
    const cal = await boot();
    cal.options.viewDidMount();
    expect(accessible).toHaveBeenCalledWith(
      document.getElementById("calendar"),
    );
  });

  it("keeps the date shown in the address and opens there next time", async () => {
    const cal = await boot();
    cal.options.datesSet({
      view: {
        currentStart: new Date("2020-11-01T00:00:00Z"),
        currentEnd: new Date("2020-11-08T00:00:00Z"),
        calendar: { getDate: () => new Date("2020-11-02T00:00:00Z") },
      },
    });
    expect(window.location.search).toBe("?date=2020-11-02");
    expect((await boot()).options.initialDate).toEqual(new Date("2020-11-02"));
  });
});
