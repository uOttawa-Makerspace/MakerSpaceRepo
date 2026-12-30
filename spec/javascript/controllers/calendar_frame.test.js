// @vitest-environment happy-dom
import {
  afterEach,
  beforeEach,
  describe,
  expect,
  it,
  onTestFinished,
  vi,
} from "vitest";
import { Application } from "@hotwired/stimulus";

import { shownView } from "../calendars/shown_view_fixture.js";
import { textsAttribute } from "../calendars/calendar_texts_fixture.js";

const created = [];
vi.mock("@fullcalendar/core", () => ({
  Calendar: class {
    constructor(el, options) {
      this.el = el;
      this.options = options;
      created.push(this);
    }
    render() {
      this.rendered = true;
    }
    destroy() {
      this.destroyed = true;
    }
  },
}));
vi.mock("@fullcalendar/daygrid", () => ({ default: "dayGrid" }));
vi.mock("@fullcalendar/timegrid", () => ({ default: "timeGrid" }));

const tooltips = [];
const disposed = [];
vi.mock("bootstrap", () => ({
  Tooltip: class {
    constructor(el, options) {
      tooltips.push({ el, options });
      el.dataset.tip = "1";
    }
    static getInstance(el) {
      return el.dataset.tip ? { dispose: () => disposed.push(el) } : null;
    }
  },
}));

const { default: CalendarFrame } =
  await import("../../../app/javascript/src/calendar_frame_controller.js");

// A page's controller that adds to each thing the frame's one offers.
class Page extends CalendarFrame {
  static values = { feed: String };
  plugins() {
    return ["more"];
  }
  calendarOptions() {
    return { ...super.calendarOptions(), events: this.feedValue };
  }
  decorate(info) {
    super.decorate(info);
    this.addTooltip(info);
  }
}

const PAGE = `
<div data-controller="page" data-page-feed-value="/feed">
  <div id="container" data-page-target="container" hidden>
    <div id="failures" data-page-target="failures" hidden></div>
    <div id="loading" data-page-target="loading" hidden></div>
    <div data-page-target="calendar" ${textsAttribute("fr")}><p id="stale">old</p></div>
  </div>
  <div id="spinner" data-page-target="spinner"></div>
</div>`;

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
let application;

async function boot() {
  document.body.innerHTML = PAGE;
  application = Application.start();
  application.register("page", Page);
  await settle();
  return created.at(-1);
}

beforeEach(() => {
  window.history.replaceState(null, "", "/");
  localStorage.clear();
  created.length = 0;
  tooltips.length = 0;
  disposed.length = 0;
});

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
});

const mounted = (extendedProps) => ({
  el: document.createElement("div"),
  event: { title: "Shift <b>", extendedProps },
});

describe("the calendar frame", () => {
  it("draws the page's calendar once, shows it and hides the spinner", async () => {
    const calendar = await boot();

    expect(created).toHaveLength(1);
    expect(calendar.rendered).toBe(true);
    expect(document.getElementById("stale")).toBeNull();
    expect(document.getElementById("container").hidden).toBe(false);
    expect(document.getElementById("spinner").hidden).toBe(true);
    expect(calendar.options.events).toBe("/feed");
    expect(calendar.options.initialView).toBe("timeGridWeek");
    expect(calendar.options.plugins).toEqual(["timeGrid", "dayGrid", "more"]);
    expect(calendar.options.locale).toBe("");
  });

  it("destroys the calendar when the element leaves the page", async () => {
    const calendar = await boot();
    document.body.innerHTML = "";
    await settle();

    expect(calendar.destroyed).toBe(true);
  });

  it("gives the calendar Toronto's wall time as now, whatever the browser's zone", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date("2027-03-21T03:30:00Z"));
    onTestFinished(() => vi.useRealTimers());
    const calendar = await boot();

    expect(calendar.options.now()).toBe("2027-03-20T23:30");
  });

  it("shows the sign while a feed is on its way", async () => {
    const calendar = await boot();
    const sign = document.getElementById("loading");

    calendar.options.loading(true);
    expect(sign.hidden).toBe(false);
    calendar.options.loading(false);
    expect(sign.hidden).toBe(true);
  });

  it("lists what each failed feed is missing, until that feed answers", async () => {
    const calendar = await boot();
    const line = document.getElementById("failures");
    const controller = application.getControllerForElementAndIdentifier(
      document.querySelector("[data-controller]"),
      "page",
    );
    const lines = () => [...line.children].map((child) => child.textContent);

    controller.setFailures("events", ["no <b>events</b>"]);
    controller.failureHandlers("imported").failure();
    expect(lines()).toEqual([
      "no <b>events</b>",
      "Les calendriers importés n'ont pas pu être chargés. Essayez de recharger la page.",
    ]);
    expect(line.querySelector("b")).toBeNull();

    controller.failureHandlers("events").success();
    expect(lines()).toHaveLength(1);
    expect(line.hidden).toBe(false);
    controller.failureHandlers("imported").success();
    expect(line.hidden).toBe(true);
    expect(calendar.rendered).toBe(true);
  });

  // FullCalendar counts the range of a failed feed as fetched and asks nothing
  // for a week or a view of it.
  it("asks a feed that failed again when another view or range is shown", async () => {
    const calendar = await boot();
    const controller = application.getControllerForElementAndIdentifier(
      document.querySelector("[data-controller]"),
      "page",
    );
    const shown = { view: shownView("timeGridWeek") };
    const asked = [];
    controller.calendar.getEventSourceById = (id) =>
      id === "gone" ? null : { refetch: () => asked.push(id) };

    calendar.options.datesSet(shown);
    expect(asked).toEqual([]);
    controller.failureHandlers("imported").failure();
    controller.setFailures("events", []);
    controller.setFailures("gone", ["no source of that name"]);
    calendar.options.datesSet(shown);
    expect(asked).toEqual(["imported"]);
    controller.failureHandlers("imported").success();
    calendar.options.datesSet(shown);
    expect(asked).toEqual(["imported"]);
  });

  it("colours an event and gives it a tooltip of text, disposed with it", async () => {
    const calendar = await boot();
    const info = mounted({ background: "#ff0000", description: "<i>x</i>" });
    calendar.options.eventDidMount(info);

    expect(info.el.getAttribute("style")).toBe("background: #ff0000");
    const content = tooltips[0].options.title;
    expect(content.textContent).toBe("Shift <b><i>x</i>");
    expect(content.querySelectorAll("b")).toHaveLength(0);
    expect(content.querySelector("i").textContent).toBe("<i>x</i>");

    calendar.options.eventWillUnmount(info);
    calendar.options.eventWillUnmount(mounted({}));
    expect(disposed).toEqual([info.el]);
  });
});

describe("the frame of a page that keeps nothing for a phone", () => {
  it("leaves no toolbar there, and does nothing on a press of a head it has not", async () => {
    await boot();
    const controller = application.getControllerForElementAndIdentifier(
      document.querySelector("[data-controller]"),
      "page",
    );

    expect(controller.phoneToolbar()).toBe(false);
    expect(() => controller.addOnPhone()).not.toThrow();
    expect(controller.listEntry({ title: "A", extendedProps: {} })).toEqual({
      title: "A",
    });
  });
});
