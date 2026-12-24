// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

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
    <div data-page-target="failures" hidden></div>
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
  vi.stubGlobal("requestAnimationFrame", (fn) => fn());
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
