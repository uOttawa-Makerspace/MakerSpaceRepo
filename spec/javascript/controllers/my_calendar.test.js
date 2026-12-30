// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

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
      this.el = el;
      this.options = { slotEventOverlap: false, ...options };
      this.rendered = false;
      this.destroyed = false;
      created.push(this);
    }
    getOption(name) {
      return this.options[name];
    }
    // FullCalendar draws each custom button with its label as its name too.
    setOption(name, value) {
      this.options[name] = value;
      if (name === "customButtons") this.labelButtons();
    }
    labelButtons() {
      Object.entries(this.options.customButtons).forEach(([name, { text }]) => {
        const button = this.el.querySelector(`.fc-${name}-button`);
        button.textContent = button.title = text;
      });
    }
    refetchEvents() {
      this.refetched = (this.refetched ?? 0) + 1;
    }
    render() {
      this.rendered = true;
      this.el.innerHTML = Object.keys(this.options.customButtons)
        .map((name) => `<button class="fc-${name}-button"></button>`)
        .join("");
      this.labelButtons();
    }
    destroy() {
      this.destroyed = true;
    }
  },
}));
vi.mock("@fullcalendar/timegrid", () => ({ default: {} }));
vi.mock("@fullcalendar/daygrid", () => ({ default: {} }));

const tooltips = [];
const disposed = [];
vi.mock("bootstrap", () => ({
  Tooltip: class {
    constructor(el, options) {
      tooltips.push({ el, options });
    }
    static getInstance(el) {
      return el.dataset.tip ? { dispose: () => disposed.push(el) } : null;
    }
  },
}));

const page = (lang) => `
<div data-controller="my-calendar" data-my-calendar-feed-url-value="/staff/my_calendar/json/3">
  <div id="calendar_container" data-my-calendar-target="container" hidden>
    <div id="calendar" data-my-calendar-target="calendar" ${textsAttribute(lang)}><p id="stale">old</p></div>
  </div>
  <div id="spinner_container" data-my-calendar-target="spinner"></div>
  <div id="failures" data-my-calendar-target="failures" hidden></div>
  <div data-my-calendar-target="loading" hidden></div>
</div>
<span class="fc-toggleOthersShifts-button" id="foreign"></span>`;

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

async function boot(lang = "en") {
  document.body.innerHTML = page(lang);
  created.length = 0;
  application = Application.start();
  application.register("my-calendar", MyCalendar);
  await settle();
  return created[0];
}

// Presses a toolbar button, as FullCalendar does: the handler is given the
// click and the button. It returns the new label, which also names the
// button (its title).
function press(cal, name) {
  const button = /** @type {HTMLElement} */ (
    document.querySelector(`.fc-${name}-button`)
  );
  cal.options.customButtons[name].click(new Event("click"), button);
  expect(button.title).toBe(button.innerHTML);
  return button.innerHTML;
}

const { default: MyCalendar } =
  await import("../../../app/javascript/controllers/my_calendar_controller.js");

let application;

afterEach(() => {
  vi.unstubAllGlobals();
  application?.stop();
  document.body.innerHTML = "";
});

beforeEach(() => {
  localStorage.clear();
  window.history.replaceState(null, "", "/");
  tooltips.length = 0;
  disposed.length = 0;
});

describe("my calendar", () => {
  it("does nothing without the controller element", async () => {
    document.body.innerHTML = '<div id="calendar"></div>';
    created.length = 0;
    application = Application.start();
    application.register("my-calendar", MyCalendar);
    await settle();
    document.dispatchEvent(new Event("turbo:load"));
    expect(created).toHaveLength(0);
  });

  it("draws once on its own calendar and clears markup left by a cached page", async () => {
    const cal = await boot();
    expect(created).toHaveLength(1);
    expect(document.getElementById("stale")).toBeNull();
    document.dispatchEvent(new Event("turbo:load"));
    expect(created).toHaveLength(1);
    expect(cal.destroyed).toBe(false);
  });

  it("destroys the calendar when the element leaves the page", async () => {
    const cal = await boot();
    document.body.innerHTML = "";
    await settle();
    expect(cal.destroyed).toBe(true);
  });

  it("disposes an event's tooltip when the event is removed", async () => {
    const cal = await boot();
    const el = document.createElement("div");
    el.dataset.tip = "1";
    cal.options.eventWillUnmount({ el });
    expect(disposed).toEqual([el]);
    cal.options.eventWillUnmount({ el: document.createElement("div") });
    expect(disposed).toHaveLength(1);
  });

  it("reads the events of the space and shows the calendar", async () => {
    const cal = await boot();
    holdRequests();
    askWeek(cal);
    expect(fetch).toHaveBeenCalledWith(
      "/staff/my_calendar/json/3?start=2027-03-14&end=2027-03-14%2B7",
      { headers: { Accept: "application/json" } },
    );
    expect(cal.rendered).toBe(true);
    expect(document.getElementById("calendar_container").hidden).toBe(false);
    expect(document.getElementById("spinner_container").hidden).toBe(true);
    expect(cal.options.customButtons.toggleEventOverlap.text).toBe(
      "Enable Event Overlap",
    );
  });

  const failed =
    "Your work schedule could not be loaded. Try reloading the page.";

  it("says that the shifts could not be loaded, until they are", async () => {
    const cal = await boot();
    const line = document.getElementById("failures");
    const requests = holdRequests();

    const first = askWeek(cal);
    requests[0](answer([], { status: 500 }));
    await first;
    expect(line.hidden).toBe(false);
    expect(line.textContent).toBe(failed);

    const again = askWeek(cal);
    requests[1](answer([]));
    await again;
    expect(line.hidden).toBe(true);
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

    expect(document.getElementById("failures").hidden).toBe(true);
  });

  it("keeps the line of the week shown when an earlier week answers late", async () => {
    const cal = await boot();
    const requests = holdRequests();
    askWeek(cal, "2027-03-14");
    const shown = askWeek(cal, "2027-03-21");

    requests[1](answer([], { status: 500 }));
    await shown;
    requests[0](answer([]));
    await delivered();

    expect(document.getElementById("failures").textContent).toBe(failed);
  });

  it("starts at the date in the address and the remembered overlap setting", async () => {
    localStorage.fullCalendarEventOverlap = "true";
    window.history.replaceState(null, "", "/?date=2026-03-02");
    const cal = await boot();
    expect(cal.options.slotEventOverlap).toBe(true);
    expect(cal.options.initialDate).toEqual(new Date("2026-03-02"));
    expect(cal.options.customButtons.toggleEventOverlap.text).toBe(
      "Disable Event Overlap",
    );
  });

  it("keeps the date shown in the address", async () => {
    const cal = await boot();
    cal.options.datesSet({
      view: {
        currentStart: new Date("2020-11-01T00:00:00Z"),
        currentEnd: new Date("2020-11-08T00:00:00Z"),
        calendar: { getDate: () => new Date("2020-11-02T00:00:00Z") },
      },
    });
    expect(window.location.search).toBe("?date=2020-11-02");
  });

  it("toggles event overlap, remembers it and relabels the button", async () => {
    const cal = await boot();
    press(cal, "toggleEventOverlap");
    expect(cal.options.slotEventOverlap).toBe(true);
    expect(localStorage.fullCalendarEventOverlap).toBe("true");
    expect(
      document.querySelector(".fc-toggleEventOverlap-button").innerHTML,
    ).toBe("Disable Event Overlap");

    press(cal, "toggleEventOverlap");
    expect(cal.options.slotEventOverlap).toBe(false);
    expect(
      document.querySelector(".fc-toggleEventOverlap-button").innerHTML,
    ).toBe("Enable Event Overlap");
  });

  it("hides other people's shifts, then shows them all again", async () => {
    const cal = await boot();
    const requests = holdRequests();
    const rows = [
      { id: "a", extendedProps: { hasCurrentUser: true } },
      { id: "b", extendedProps: { hasCurrentUser: false } },
    ];
    const ids = async (week) =>
      (await askWeek(cal, week)).rows.map((r) => r.id);
    const first = ids("2027-03-14");
    requests[0](answer(rows));
    expect(await first).toEqual(["a", "b"]);

    expect(press(cal, "toggleOthersShifts")).toBe("Show All Shifts");
    expect(cal.refetched).toBe(1);
    expect(await ids("2027-03-14")).toEqual(["a"]);
    // and so in every week asked for while the button says so
    const next = ids("2027-03-21");
    requests[1](answer(rows));
    expect(await next).toEqual(["a"]);
    expect(document.getElementById("foreign").innerHTML).toBe("");

    expect(press(cal, "toggleOthersShifts")).toBe("Show My Shifts Only");
    expect(cal.refetched).toBe(2);
    expect(await ids("2027-03-21")).toEqual(["a", "b"]);
  });

  it("names its buttons in French on a French page", async () => {
    const cal = await boot("fr");
    const { toggleOthersShifts, toggleEventOverlap } =
      cal.options.customButtons;
    expect(toggleOthersShifts.text).toBe("Afficher seulement mes quarts");
    expect(toggleEventOverlap.text).toBe(
      "Activer le chevauchement des événements",
    );

    expect(press(cal, "toggleOthersShifts")).toBe("Afficher tous les quarts");
    expect(press(cal, "toggleOthersShifts")).toBe(
      "Afficher seulement mes quarts",
    );
    expect(press(cal, "toggleEventOverlap")).toBe(
      "Désactiver le chevauchement des événements",
    );
  });

  it("decorates a mounted event with a tooltip and user colour", async () => {
    const cal = await boot();
    const el = document.createElement("div");
    cal.options.eventDidMount({
      el,
      event: {
        title: "Shift",
        extendedProps: { description: "Desk", background: "#ff0000" },
      },
    });
    expect(el.getAttribute("style")).toBe("background: #ff0000");
    expect(tooltips[0].options.title.innerHTML).toBe("Shift<br><i>Desk</i>");
  });

  it("leaves an event without a description or colour plain", async () => {
    const cal = await boot();
    const el = document.createElement("div");
    cal.options.eventDidMount({
      el,
      event: { title: "Shift", extendedProps: {} },
    });
    expect(el.getAttribute("style")).toBeNull();
    expect(tooltips[0].options.title.innerHTML).toBe("Shift");
  });

  it("shows markup in a title or description as text", async () => {
    const cal = await boot();
    const el = document.createElement("div");
    cal.options.eventDidMount({
      el,
      event: {
        title: "<img src=x onerror=alert(1)>",
        extendedProps: { description: "<b>bold</b>" },
      },
    });
    const content = tooltips[0].options.title;
    expect(content.querySelector("img, b")).toBeNull();
    expect(content.textContent).toBe("<img src=x onerror=alert(1)><b>bold</b>");
    expect(content.querySelector("i").textContent).toBe("<b>bold</b>");
  });
});

describe("the work schedule on a phone", () => {
  it("keeps the button that shows other rows, and says what a shift is about", async () => {
    await boot();
    const controller = application.getControllerForElementAndIdentifier(
      document.querySelector('[data-controller="my-calendar"]'),
      "my-calendar",
    );

    expect(controller.phoneToolbar()).toEqual({
      left: "",
      center: "toggleOthersShifts",
      right: "",
    });
    expect(
      controller.listEntry({
        title: "Build shift",
        extendedProps: { description: "Bins" },
      }),
    ).toEqual({ title: "Build shift", detail: "Bins" });
    expect(
      controller.listEntry({
        title: "Long name",
        extendedProps: { titleAlone: "Short" },
      }),
    ).toEqual({ title: "Short", detail: undefined });
  });
});
