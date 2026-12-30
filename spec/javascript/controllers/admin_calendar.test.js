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

import { textsAttribute } from "../calendars/calendar_texts_fixture.js";
import { shownView } from "../calendars/shown_view_fixture.js";

// A stand-in for FullCalendar that records its options and lets the test play
// the calendar's part: ask each source for a range, refetch one source.
const created = [];
vi.mock("@fullcalendar/core", () => ({
  // the new look's staff view (staff_view.test.js draws it)
  createPlugin: (plugin) => plugin,
  sliceEvents: () => [],
  Calendar: class {
    constructor(el, options) {
      this.el = el;
      this.options = { weekends: true, ...options };
      this.view = {
        type: "dayGridMonth",
        activeStart: new Date("2027-03-14T04:00:00Z"),
        activeEnd: new Date("2027-03-21T04:00:00Z"),
      };
      this.drawn = {};
      this.failed = {};
      this.sources = {};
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
    render() {
      this.rendered = true;
      this.el.innerHTML = Object.keys(this.options.customButtons)
        .map((name) => `<button class="fc-${name}-button"></button>`)
        .join("");
      this.labelButtons();
    }
    labelButtons() {
      Object.entries(this.options.customButtons).forEach(([name, { text }]) => {
        const button = this.el.querySelector(`.fc-${name}-button`);
        button.textContent = button.title = text;
      });
    }
    destroy() {
      this.destroyed = true;
    }
    source(id) {
      return this.options.eventSources.find((source) => source.id === id);
    }
    ask(id, info) {
      this.info = info;
      this.source(id).events(
        info,
        (rows) => (this.drawn[id] = rows),
        (error) => (this.failed[id] = error),
      );
    }
    askAll(info) {
      this.options.eventSources.forEach((source) => this.ask(source.id, info));
    }
    refetchEvents() {
      this.refetched = (this.refetched || 0) + 1;
      if (!this.info) return;
      this.options.eventSources.forEach((source) =>
        this.ask(source.id, this.info),
      );
    }
    getEvents() {
      return Object.entries(this.drawn).flatMap(([id, rows]) =>
        rows.map((row) => ({ ...row, source: { id } })),
      );
    }
    formatDate(text, { weekday, month }) {
      return weekday || text.slice(...(month ? [5, 10] : [11, 16]));
    }
    // one object for each source, whose refetch a test can watch
    getEventSourceById(id) {
      return (this.sources[id] ??= {
        refetch: () => this.ask(id, this.info),
      });
    }
  },
}));
vi.mock("@fullcalendar/timegrid", () => ({ default: {} }));
vi.mock("@fullcalendar/daygrid", () => ({ default: {} }));
vi.mock("@fullcalendar/interaction", () => ({ default: {} }));

const tooltips = [];
// the elements whose tooltip was asked to close
const closed = [];
// the elements whose dropdown was asked to close
const hidden = [];
vi.mock("bootstrap", () => ({
  Dropdown: {
    getInstance: (el) =>
      el.dataset.adminCalendarKindParam === "publish"
        ? null
        : {
            hide: () => hidden.push(el.id || el.dataset.adminCalendarKindParam),
          },
  },
  Tooltip: class {
    // the imported calendar's sign has none
    static getInstance(el) {
      if (el.id === "unreadable-cal3") return null;
      return { hide: () => closed.push(el.id) };
    }
    constructor(el, options) {
      tooltips.push({ el, options });
    }
  },
}));

const closeSaved = vi.fn();
vi.mock("../../../app/javascript/src/calendar_dialog.js", () => ({
  closeSaved,
}));

const eventClick = vi.fn();
const eventCreate = vi.fn();
vi.mock("../../../app/javascript/src/calendar_helper.js", () => ({
  eventClick,
  eventCreate,
}));

const { default: CalendarSaved } =
  await import("../../../app/javascript/controllers/calendar_saved_controller.js");
const { default: AdminCalendar } =
  await import("../../../app/javascript/controllers/admin_calendar_controller.js");

const box = (target, id, value, action, { checked = true, color } = {}) =>
  `<input type="checkbox" id="${id}" value="${value}" ${checked ? "checked" : ""} ${color ? `data-color="${color}"` : ""} data-admin-calendar-target="${target}" data-action="admin-calendar#${action}">`;

// A drafts button with its menu, as the page draws it.
const draftsForm = (kind) => `<form>
  <button type="button" id="${kind}" data-admin-calendar-target="${kind}Drafts" data-action="show.bs.dropdown->admin-calendar#countDrafts hide.bs.dropdown->admin-calendar#forgetQuestion" data-admin-calendar-kind-param="${kind}"></button>
  <input type="hidden" name="view_start_date" value="2027-03-14T00:00:00"><input type="hidden" name="view_end_date" value="2027-03-21T00:00:00">
  <p data-question></p><input type="submit" hidden></form>`;

function page({
  hidden = {},
  lang = "en",
  newLook = false,
  stay = false,
  head = false,
} = {}) {
  const shown = (param, value) => !(hidden[param] || []).includes(value);
  return `
<div data-controller="admin-calendar" data-admin-calendar-events-url-value="/admin/events/json/7" data-admin-calendar-unavailabilities-url-value="/admin/calendar/unavailabilities_json/7" data-admin-calendar-imported-url-value="/admin/calendar/imported_calendars_json/7" data-admin-calendar-drafts-url-value="/admin/events/drafts/7"${newLook ? ' data-admin-calendar-new-look-value="true" data-admin-calendar-elsewhere-url-value="/admin/calendar/events_elsewhere_json/7" data-action="away-list:pick->admin-calendar#openAway"' : ""}${stay ? ' data-admin-calendar-stay-value="true"' : ""}>
  <section id="calendar_container" data-admin-calendar-target="container" hidden>
    ${box("allStaffEvents", "checkbox-all-events", "all-events", "toggleAllStaffEvents", { color: "#919191" })}
    ${box("allStaff", "checkbox-all", "all", "toggleAllStaff", { color: "#919191" })}
    ${[5, 6]
      .map(
        (id) => `<div>
      ${box("staffEvents", `checkbox-events-${id}`, id, "toggleStaffEvents", { checked: shown("hidden_staff_events", String(id)), color: "#f00" })}
      ${box("staff", `checkbox-${id}`, id, "toggleStaff", { checked: shown("hidden_staff", String(id)) })}
      <span data-user-id="${id}" data-admin-calendar-target="hours"></span></div>`,
      )
      .join("")}
    ${box("eventType", "checkbox-shift", "shift", "toggleEventType", { checked: shown("hidden_events", "shift") })}
    ${box("eventType", "checkbox-training", "training", "toggleEventType")}
    ${box("importedCalendar", "checkbox-cal1", "cal1", "toggleImportedCalendar")}
    ${[5, 6].map((id) => `<span id="unreadable-${id}" data-admin-calendar-target="unreadableStaff" data-id="${id}" hidden></span>`).join("")}
    <span id="unreadable-cal3" data-admin-calendar-target="unreadableCalendar" data-id="cal3" hidden></span>
    ${draftsForm("publish")}
    ${draftsForm("delete")}
    <input class="view_start_date" data-admin-calendar-target="viewStart"><input class="view_end_date" data-admin-calendar-target="viewEnd">
    <div id="calendar" data-admin-calendar-target="calendar" ${textsAttribute(lang)}><p id="stale">old</p></div>
  </section>
  <div id="spinner_container" data-admin-calendar-target="spinner"></div>${head ? '<div id="head" data-admin-calendar-target="phoneHead"></div>' : ""}
  <div id="failures" data-admin-calendar-target="failures" hidden></div>
  <div id="busy" data-admin-calendar-target="loading" hidden></div>
  <div id="eventModal" data-admin-calendar-target="dialog"></div>
</div>`;
}

const events = [
  {
    id: "shift",
    events: [
      {
        id: "event-1",
        title: "Opening",
        extendedProps: { eventType: "shift", assignedUsers: [{ id: 5 }] },
      },
      {
        id: "event-2",
        title: "Closing",
        extendedProps: {
          eventType: "shift",
          assignedUsers: [{ id: 5 }, { id: 6 }],
        },
      },
      {
        id: "event-3",
        title: "Orphan",
        extendedProps: { eventType: "shift", assignedUsers: [{ id: null }] },
      },
    ],
  },
  {
    id: "training",
    events: [
      {
        id: "event-4",
        title: "Training",
        extendedProps: {
          eventType: "training",
          assignedUsers: [{ id: 0, name: "Unassigned" }],
        },
      },
      {
        id: "event-5",
        title: "Broken",
        extendedProps: { eventType: "training", assignedUsers: [{ id: 0 }] },
      },
    ],
  },
];

const staff = [
  {
    id: 6,
    name: "Bob",
    color: "#0f0",
    unavailabilities: [
      {
        id: `11@${Date.UTC(2027, 2, 15, 14) / 1000}`,
        title: "🚫 Bob - Busy (Admin)",
        start: "2027-03-15T10:00:00-04:00",
        end: "2027-03-15T11:00:00-04:00",
        extendedProps: {
          name: "Bob",
          recordId: 11,
          eventType: "unavailability",
          isAdminCreated: true,
        },
      },
    ],
  },
  {
    id: 5,
    name: "Ann",
    color: "#f00",
    // an occurrence of Ann's external calendar: no record, not editable
    unavailabilities: [
      { id: "ext@1", title: "🚫 Ann - Away", extendedProps: { name: "Ann" } },
    ],
  },
];

const imported = [
  {
    id: "cal1",
    color: "#00f",
    events: [{ id: "a", groupId: "cal1", title: "Class" }],
  },
  {
    id: "cal2",
    color: "#0ff",
    events: [{ id: "b", groupId: "cal2", title: "Hours" }],
  },
];

const elsewhere = [5, 6].map((userId) => ({
  id: `elsewhere-9-${userId}`,
  extendedProps: { elsewhere: { userId, space: "Brunsfield" } },
}));

// What the drafts address answers: the ids of the drafts each button would act on.
let drafts;

let fetchMock;
function stubFetch({ ok = true } = {}) {
  fetchMock = vi.fn(async (url) => {
    const body = url.startsWith("/admin/events/json/")
      ? events
      : url.includes("unavailabilities_json")
        ? staff
        : url.includes("events_elsewhere_json")
          ? elsewhere
          : url.startsWith("/admin/events/drafts/")
            ? drafts
            : imported;
    return {
      ok,
      status: ok ? 200 : 500,
      json: async () => structuredClone(body),
      text: async () => JSON.stringify(body),
    };
  });
  vi.stubGlobal("fetch", fetchMock);
}

const WEEK = { startStr: "2027-03-14T00:00:00", endStr: "2027-03-21T00:00:00" };
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const titles = (rows) => (rows || []).map((row) => row.title);
const $ = (id) => /** @type {HTMLInputElement} */ (document.getElementById(id));
let application;

async function boot({
  url = "http://localhost/admin/calendar",
  hidden,
  lang,
  newLook,
  stay,
  head,
  asked = true,
} = {}) {
  window.happyDOM.setURL(url);
  document.documentElement.lang = lang ?? "en";
  document.body.innerHTML = page({ hidden, lang, newLook, stay, head });
  created.length = 0;
  // one of an earlier boot would take this page's elements too
  application?.stop();
  application = Application.start();
  application.register("admin-calendar", AdminCalendar);
  application.register("calendar-saved", CalendarSaved);
  await settle();
  const calendar = created[0];
  if (asked) calendar.askAll(WEEK);
  await settle();
  return calendar;
}

// Presses a toolbar button the calendar drew, as FullCalendar does: the
// handler is given the click and the button.
function press(calendar, name) {
  const button = calendar.el.querySelector(`.fc-${name}-button`);
  calendar.options.customButtons[name].click(new Event("click"), button);
}

async function click(id) {
  $(id).click();
  await settle();
}

beforeEach(() => {
  localStorage.clear();
  tooltips.length = 0;
  closed.length = 0;
  eventClick.mockClear();
  eventCreate.mockClear();
  window.scrollTo = vi.fn();
  vi.spyOn(console, "error").mockImplementation(() => {});
  drafts = { publish: [], delete: [] };
  stubFetch();
});

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
  vi.restoreAllMocks();
});

describe("a saved dialog", () => {
  it("closes the dialog and asks the events and unavailabilities again, not the imported calendars", async () => {
    const calendar = await boot();
    fetchMock.mockClear();
    events[0].events[0].title = "Opening (renamed)";
    onTestFinished(() => (events[0].events[0].title = "Opening"));

    document.body.insertAdjacentHTML(
      "beforeend",
      `<span data-controller="calendar-saved" data-calendar-saved-admin-calendar-outlet="[data-controller~=admin-calendar]"></span>`,
    );
    await settle();

    expect(closeSaved).toHaveBeenCalledWith($("eventModal"));
    expect(fetchMock.mock.calls.map(([url]) => url.split("?")[0])).toEqual([
      "/admin/events/json/7",
      "/admin/calendar/unavailabilities_json/7",
    ]);
    expect(titles(calendar.drawn.events)).toContain("Opening (renamed)");
  });
});

describe("loading the calendar", () => {
  it("draws on an empty calendar element, shows it and hides the spinner", async () => {
    const calendar = await boot();

    expect(calendar.rendered).toBe(true);
    expect(document.getElementById("stale")).toBeNull();
    expect($("calendar_container").hidden).toBe(false);
    expect($("spinner_container").hidden).toBe(true);
    expect(window.scrollTo).toHaveBeenCalledWith(
      expect.objectContaining({ behavior: "instant" }),
    );
  });

  it("leaves the page at the top when a message above the calendar is to be read", async () => {
    await boot({ stay: true });

    expect(window.scrollTo).not.toHaveBeenCalled();
  });

  it("asks each feed for the range shown", async () => {
    await boot();

    expect(fetchMock.mock.calls.map(([url]) => url)).toEqual([
      "/admin/events/json/7?start=2027-03-14T00%3A00%3A00&end=2027-03-21T00%3A00%3A00",
      "/admin/calendar/unavailabilities_json/7?start=2027-03-14T00%3A00%3A00&end=2027-03-21T00%3A00%3A00",
      "/admin/calendar/imported_calendars_json/7?start=2027-03-14T00%3A00%3A00&end=2027-03-21T00%3A00%3A00",
    ]);
  });

  it("asks again for a new range, and not for the same range", async () => {
    const calendar = await boot();
    calendar.ask("events", WEEK);
    await settle();
    expect(fetchMock).toHaveBeenCalledTimes(3);

    calendar.ask("events", {
      startStr: "2027-03-21T00:00:00",
      endStr: "2027-03-28T00:00:00",
    });
    await settle();
    expect(fetchMock).toHaveBeenCalledTimes(4);
  });

  it("tells the calendar when a feed fails", async () => {
    stubFetch({ ok: false });
    const calendar = await boot();

    expect(calendar.failed.events.message).toBe(
      "/admin/events/json/7 answered 500",
    );
    expect(calendar.drawn.events).toBeUndefined();
  });

  it("asks again after a failed request when a filter redraws the same range", async () => {
    stubFetch({ ok: false });
    const calendar = await boot();
    stubFetch();
    await click("checkbox-cal1");

    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(titles(calendar.drawn.imported)).toEqual(["Hours"]);
  });

  it("paints the filter boxes in their colours", async () => {
    await boot();

    expect($("checkbox-events-5").style.backgroundColor).toBe("#f00");
    expect($("checkbox-all").style.borderColor).toBe("#919191");
    expect($("checkbox-shift").style.backgroundColor).toBe("");
  });

  it("removes the calendar when the element leaves the page", async () => {
    const calendar = await boot();
    document.body.innerHTML = "";
    await settle();

    expect(calendar.destroyed).toBe(true);
  });
});

describe("the rows drawn", () => {
  it("draws every event of every group", async () => {
    const calendar = await boot();

    expect(titles(calendar.drawn.events)).toEqual([
      "Opening",
      "Closing",
      "Orphan",
      "Training",
      "Broken",
    ]);
  });

  it("draws each unavailability occurrence as sent, in its staff member's colour, an external one not editable", async () => {
    const calendar = await boot();
    const [busy, away] = calendar.drawn.unavailabilities;

    expect(busy).toMatchObject({
      color: "#0f0",
      start: "2027-03-15T10:00:00-04:00",
      end: "2027-03-15T11:00:00-04:00",
      extendedProps: {
        name: "Bob",
        recordId: 11,
        eventType: "unavailability",
        userId: 6,
        isAdminCreated: true,
      },
    });
    expect(away).toMatchObject({ color: "#f00", extendedProps: { userId: 5 } });
    expect(away.extendedProps).not.toHaveProperty("eventType");
  });

  it("draws each imported event in its calendar's colour", async () => {
    const calendar = await boot();

    expect(calendar.drawn.imported.map((row) => row.color)).toEqual([
      "#00f",
      "#0ff",
    ]);
  });
});

describe("filters", () => {
  it("starts from the boxes the page ticked", async () => {
    const calendar = await boot({
      hidden: { hidden_events: ["shift"], hidden_staff: ["6"] },
    });

    expect(titles(calendar.drawn.events)).toEqual(["Training", "Broken"]);
    expect(titles(calendar.drawn.unavailabilities)).toEqual(["🚫 Ann - Away"]);
  });

  it("hides and shows an event type without asking the feed again, and records it in the address", async () => {
    const calendar = await boot();
    await click("checkbox-training");

    expect(titles(calendar.drawn.events)).toEqual([
      "Opening",
      "Closing",
      "Orphan",
    ]);
    expect(
      new URL(window.location.href).searchParams.get("hidden_events"),
    ).toBe("training");
    expect(fetchMock).toHaveBeenCalledTimes(3);

    await click("checkbox-training");
    expect(titles(calendar.drawn.events)).toHaveLength(5);
    expect(window.location.search).toBe("");
  });

  it("keeps several hidden types in one comma separated parameter", async () => {
    await boot();
    await click("checkbox-shift");
    await click("checkbox-training");

    expect(
      new URL(window.location.href).searchParams.get("hidden_events"),
    ).toBe("shift,training");
  });

  it("hides an event only when every staff member assigned to it is hidden", async () => {
    const calendar = await boot();
    await click("checkbox-events-5");

    expect(titles(calendar.drawn.events)).toEqual([
      "Closing",
      "Orphan",
      "Training",
      "Broken",
    ]);
    expect($("checkbox-all-events").checked).toBe(false);
    expect(window.location.search).toBe("?hidden_staff_events=5");

    await click("checkbox-events-6");
    expect(titles(calendar.drawn.events)).toEqual([
      "Orphan",
      "Training",
      "Broken",
    ]);
  });

  it("ticks and unticks every staff events box with the all events box", async () => {
    const calendar = await boot();
    await click("checkbox-all-events");

    expect($("checkbox-events-5").checked).toBe(false);
    expect($("checkbox-events-6").checked).toBe(false);
    expect(window.location.search).toBe("?hidden_staff_events=5%2C6");
    expect(titles(calendar.drawn.events)).toEqual([
      "Orphan",
      "Training",
      "Broken",
    ]);

    await click("checkbox-all-events");
    expect($("checkbox-events-5").checked).toBe(true);
    expect(window.location.search).toBe("");
  });

  it("hides one staff member's unavailabilities and unticks All Staff", async () => {
    const calendar = await boot();
    await click("checkbox-6");

    expect(titles(calendar.drawn.unavailabilities)).toEqual(["🚫 Ann - Away"]);
    expect($("checkbox-all").checked).toBe(false);
    expect(window.location.search).toBe("?hidden_staff=6");

    await click("checkbox-6");
    expect(titles(calendar.drawn.unavailabilities)).toHaveLength(2);
    expect($("checkbox-all").checked).toBe(false);
  });

  it("ticks and unticks every staff box with All Staff", async () => {
    const calendar = await boot();
    await click("checkbox-all");

    expect($("checkbox-5").checked).toBe(false);
    expect(titles(calendar.drawn.unavailabilities)).toEqual([]);
    expect(window.location.search).toBe("?hidden_staff=5%2C6");

    await click("checkbox-all");
    expect(titles(calendar.drawn.unavailabilities)).toHaveLength(2);
  });

  it("hides and shows an imported calendar", async () => {
    const calendar = await boot();
    await click("checkbox-cal1");

    expect(titles(calendar.drawn.imported)).toEqual(["Hours"]);
    expect(window.location.search).toBe("?hidden_calendars=cal1");
  });

  it("drops hidden ids the page no longer lists and keeps other parameters", async () => {
    await boot({
      url: "http://localhost/admin/calendar?hidden_staff=99&view=x",
    });
    await click("checkbox-shift");

    expect(window.location.search).toBe("?view=x&hidden_events=shift");
  });

  it("replaces the address, so a filter click adds no step to the history", async () => {
    await boot();
    const steps = window.history.length;

    await click("checkbox-shift");

    expect(window.history.length).toBe(steps);
    expect(window.history.state.turbo).toBeDefined();
  });
});

describe("calendar options", () => {
  it("opens the event modal for a clicked event and a selected range", async () => {
    const calendar = await boot();
    calendar.options.eventClick({ event: { id: "x" } });
    calendar.options.select({ startStr: "a" });

    expect(eventClick).toHaveBeenCalledWith({ id: "x" });
    expect(eventCreate).toHaveBeenCalledWith({ startStr: "a" });
  });

  it("labels the toolbar buttons, then toggles weekends and relabels", async () => {
    const calendar = await boot();
    const weekends = calendar.el.querySelector(".fc-toggleWeekends-button");
    expect(weekends.textContent).toBe("Hide Weekends");

    press(calendar, "toggleWeekends");
    expect(calendar.options.weekends).toBe(false);
    expect(weekends.textContent).toBe("Show Weekends");
    expect(weekends.title).toBe("Show Weekends");
    expect(calendar.refetched).toBe(1);
  });

  it("toggles event overlap, remembers it and relabels the button", async () => {
    const calendar = await boot();
    const overlap = calendar.el.querySelector(".fc-toggleEventOverlap-button");
    expect(overlap.textContent).toBe("Enable Event Overlap");

    press(calendar, "toggleEventOverlap");
    expect(calendar.options.slotEventOverlap).toBe(true);
    expect(localStorage.fullCalendarEventOverlap).toBe("true");
    expect(overlap.textContent).toBe("Disable Event Overlap");
    expect(overlap.title).toBe("Disable Event Overlap");
  });

  it("names its buttons, drafts and hours in French on a French page", async () => {
    localStorage.fullCalendarEventOverlap = "true";
    const calendar = await boot({ lang: "fr" });
    const label = (name) => {
      const button = calendar.el.querySelector(`.fc-${name}-button`);
      expect(button.title).toBe(button.textContent);
      return button.textContent;
    };
    expect(label("toggleWeekends")).toBe("Masquer les fins de semaine");
    expect(label("toggleEventOverlap")).toBe(
      "Désactiver le chevauchement des événements",
    );

    press(calendar, "toggleWeekends");
    press(calendar, "toggleEventOverlap");
    expect(label("toggleWeekends")).toBe("Afficher les fins de semaine");
    expect(label("toggleEventOverlap")).toBe(
      "Activer le chevauchement des événements",
    );

    calendar.options.datesSet({ view: shownView("timeGridWeek") });
    expect($("publish").innerText).toBe(
      "Publier les brouillons de cette semaine",
    );
    calendar.options.datesSet({ view: shownView("dayGridMonth") });
    expect($("delete").innerText).toBe(
      "Supprimer les brouillons de ce mois-ci",
    );

    calendar.options.eventsSet([]);
    expect(document.querySelector("[data-user-id]").textContent).toBe("0 h");
  });

  it("starts with overlap on and the date in the address", async () => {
    localStorage.fullCalendarEventOverlap = "true";
    const calendar = await boot({
      url: "http://localhost/admin/calendar?date=2027-03-16",
    });

    expect(calendar.options.slotEventOverlap).toBe(true);
    expect(calendar.options.initialDate).toEqual(new Date("2027-03-16"));
  });

  it("decorates a mounted event, its title and description as text", async () => {
    const calendar = await boot();
    const el = document.createElement("div");
    calendar.options.eventDidMount({
      el,
      event: {
        title: "<b>Shift</b>",
        extendedProps: {
          description: "<img src=x>",
          background: "#123456",
          isAdminCreated: true,
        },
      },
    });

    expect(el.classList.contains("admin-created-unavailability")).toBe(true);
    expect(el.getAttribute("style")).toBe("background: #123456");
    const content = tooltips[0].options.title;
    expect(content.innerHTML).toBe(
      "&lt;b&gt;Shift&lt;/b&gt;<br><i>&lt;img src=x&gt;</i>",
    );
  });

  it("shows an unavailability by name only, its whole title kept for screen readers", async () => {
    const calendar = await boot();
    const event = {
      title: "🚫 Ann <b> - Lecture",
      extendedProps: { staffName: "Ann <b>" },
    };
    const drawn = (type, timeText = "9:00 - 12:00") =>
      calendar.options
        .eventContent({ event, timeText, view: { type } })
        .domNodes.map((node) => node.textContent);
    const { domNodes } = calendar.options.eventContent({
      event,
      timeText: "",
      view: { type: "timeGridWeek" },
    });

    expect(drawn("timeGridWeek")).toEqual([
      "Ann <b>",
      "9:00 - 12:00 🚫 Ann <b> - Lecture",
    ]);
    expect(drawn("dayGridMonth", "9a")).toEqual([
      "9a Ann <b>",
      "9a 🚫 Ann <b> - Lecture",
    ]);
    // a whole day has no time to say
    expect(drawn("dayGridMonth", "")).toEqual([
      "Ann <b>",
      "🚫 Ann <b> - Lecture",
    ]);
    expect(domNodes[0].getAttribute("aria-hidden")).toBe("true");
    expect(domNodes[1].className).toBe("visually-hidden");
    expect(
      calendar.options.eventContent({
        event: { title: "Shift", extendedProps: {} },
      }),
    ).toBe(true);
  });

  it("fades an unavailability into the page, and leaves its ink to the stylesheet", async () => {
    const calendar = await boot();
    const el = document.createElement("div");
    // happy-dom does not read color-mix(), so what is set is kept as written
    const style = { backgroundColor: "" };
    Object.defineProperty(el, "style", { value: style });
    calendar.options.eventDidMount({
      el,
      timeText: "9:00 - 12:00",
      event: {
        title: "Away",
        backgroundColor: "#ffd700",
        extendedProps: { staffName: "Ann" },
      },
    });
    expect(tooltips.at(-1).options.title.textContent).toBe("9:00 - 12:00 Away");

    expect(style.backgroundColor).toBe(
      "color-mix(in srgb, #ffd700 30%, var(--bs-body-bg))",
    );
    expect(el.dataset.ink).toBeUndefined();
  });

  it("leaves a plain event undecorated", async () => {
    const calendar = await boot();
    const el = document.createElement("div");
    calendar.options.eventDidMount({
      el,
      event: { title: "Plain", extendedProps: {} },
    });

    expect(el.classList.contains("admin-created-unavailability")).toBe(false);
    expect(el.getAttribute("style")).toBeNull();
    expect(tooltips[0].options.title.innerHTML).toBe("Plain");
  });

  it("keeps the date in the address, fills the range fields and names the draft buttons for the view", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date("2026-12-23T12:00:00Z"));
    onTestFinished(() => vi.useRealTimers());
    const calendar = await boot();
    calendar.options.datesSet({
      startStr: "2027-03-14T00:00:00",
      endStr: "2027-03-21T00:00:00",
      view: {
        type: "timeGridWeek",
        currentStart: new Date("2027-03-14T00:00:00Z"),
        currentEnd: new Date("2027-03-21T00:00:00Z"),
        calendar: { getDate: () => new Date("2027-03-16T00:00:00Z") },
      },
    });

    expect(window.location.search).toBe("?date=2027-03-16");
    expect(document.querySelector(".view_start_date").value).toBe(
      "2027-03-14T00:00:00",
    );
    expect(document.querySelector(".view_end_date").value).toBe(
      "2027-03-21T00:00:00",
    );
    expect($("publish").innerText).toBe("Publish This Week's Drafts");

    calendar.options.datesSet({
      startStr: "a",
      endStr: "b",
      view: shownView("dayGridMonth"),
    });
    expect($("delete").innerText).toBe("Delete This Month's Drafts");
  });

  it("fills the range fields of the week drawn though the browser refuses the address change", async () => {
    const calendar = await boot();
    vi.spyOn(window.history, "replaceState").mockImplementation(() => {
      throw new DOMException("Too many calls", "SecurityError");
    });

    expect(() =>
      calendar.options.datesSet({
        startStr: "2025-03-16T00:00:00",
        endStr: "2025-03-23T00:00:00",
        view: {
          type: "timeGridWeek",
          currentStart: new Date("2025-03-16T00:00:00Z"),
          currentEnd: new Date("2025-03-23T00:00:00Z"),
          calendar: { getDate: () => new Date("2025-03-18T00:00:00Z") },
        },
      }),
    ).toThrow("Too many calls");

    expect(document.querySelector(".view_start_date").value).toBe(
      "2025-03-16T00:00:00",
    );
    expect(document.querySelector(".view_end_date").value).toBe(
      "2025-03-23T00:00:00",
    );
  });

  it("shows each staff member's hours in the events shown within the view", async () => {
    const calendar = await boot();
    const at = (iso) => new Date(iso);
    calendar.options.eventsSet([
      {
        start: at("2027-03-15T13:00:00Z"),
        end: at("2027-03-15T16:00:00Z"),
        extendedProps: { assignedUsers: [{ id: 5 }, { id: 6 }], hours: 3 },
      },
      {
        start: at("2027-03-16T13:00:00Z"),
        end: at("2027-03-16T14:30:00Z"),
        extendedProps: { assignedUsers: [{ id: 5 }], hours: 1.5 },
      },
      {
        start: at("2027-03-21T13:00:00Z"),
        end: at("2027-03-21T14:00:00Z"),
        extendedProps: { assignedUsers: [{ id: 5 }], hours: 1 },
      },
      {
        start: at("2027-03-15T13:00:00Z"),
        end: at("2027-03-15T14:00:00Z"),
        extendedProps: {},
      },
    ]);

    const hours = [...document.querySelectorAll("[data-user-id]")].map(
      (badge) => badge.textContent,
    );
    expect(hours).toEqual(["4.5 hrs", "3 hrs"]);
  });

  it("rounds each staff member's hours to a tenth, in the page's language", async () => {
    for (const [lang, shown] of [
      ["en", ["2.5 hrs", "1.3 hrs"]],
      ["fr", ["2,5 h", "1,3 h"]],
    ]) {
      application?.stop();
      const calendar = await boot({ lang });
      const at = (iso) => new Date(iso);
      calendar.options.eventsSet([
        {
          start: at("2027-03-15T13:00:00Z"),
          end: at("2027-03-15T14:20:00Z"),
          extendedProps: {
            assignedUsers: [{ id: 5 }, { id: 6 }],
            hours: 80 / 60,
          },
        },
        {
          start: at("2027-03-16T13:00:00Z"),
          end: at("2027-03-16T14:12:00Z"),
          extendedProps: { assignedUsers: [{ id: 5 }], hours: 1.2 },
        },
      ]);

      const hours = [...document.querySelectorAll("[data-user-id]")].map(
        (badge) => badge.textContent,
      );
      expect(hours).toEqual(shown);
    }
  });

  it("counts an event whose end the calendar dropped", async () => {
    const calendar = await boot();
    calendar.options.eventsSet([
      {
        start: new Date("2027-03-15T13:00:00Z"),
        end: null,
        extendedProps: { assignedUsers: [{ id: 5 }], hours: 1 },
      },
    ]);

    expect(document.querySelector("[data-user-id]").textContent).toBe("1 hrs");
  });

  // On the night the clocks go forward, 1:00 to 4:00 is two hours.
  it("adds up the hours the feed sends, not those between an event's times", async () => {
    const calendar = await boot();
    const night = (hours) => ({
      start: new Date("2027-03-15T13:00:00Z"),
      end: new Date("2027-03-15T16:00:00Z"),
      extendedProps: { assignedUsers: [{ id: 5 }], hours },
    });
    calendar.options.eventsSet([night(2)]);
    expect(document.querySelector("[data-user-id]").textContent).toBe("2 hrs");

    // 4.35 hours, which added as floating numbers falls just short of it
    calendar.options.eventsSet([night(1.45), night(1.45), night(1.45)]);
    expect(document.querySelector("[data-user-id]").textContent).toBe(
      "4.4 hrs",
    );
  });

  it("writes the hours the default way on a page that names no language", async () => {
    const calendar = await boot();
    document.documentElement.lang = "";
    calendar.options.eventsSet([
      {
        start: new Date("2027-03-15T13:00:00Z"),
        end: new Date("2027-03-15T14:30:00Z"),
        extendedProps: { assignedUsers: [{ id: 5 }], hours: 1.5 },
      },
    ]);

    expect(document.querySelector("[data-user-id]").textContent).toBe(
      `${(1.5).toLocaleString()} hrs`,
    );
  });
});

describe("the question of a drafts button", () => {
  const question = (kind) => $(kind).form.querySelector("[data-question]");
  const confirm = (kind) =>
    /** @type {HTMLInputElement} */ (
      $(kind).form.querySelector("[type=submit]")
    );
  async function open(kind) {
    $(kind).dispatchEvent(new Event("show.bs.dropdown", { bubbles: true }));
    await settle();
  }
  // Draws an element for a row, as FullCalendar does.
  function draw(
    calendar,
    id,
    {
      source = "events",
      isMirror = false,
      into = $("calendar"),
      draft = true,
    } = {},
  ) {
    const el = document.createElement("a");
    into.append(el);
    calendar.options.eventDidMount({
      el,
      isMirror,
      event: {
        id,
        title: id,
        source: { id: source },
        extendedProps: { draft },
      },
    });
    return el;
  }

  // a page restored from Turbo's cache holds the menu as it was left
  it("offers nothing by a button left shown from an earlier visit", async () => {
    await boot();
    drafts.delete = ["event-1"];
    await open("delete");
    expect(confirm("delete").hidden).toBe(false);

    application.stop();
    application = Application.start();
    application.register("admin-calendar", AdminCalendar);
    application.register("calendar-saved", CalendarSaved);
    await settle();

    expect(confirm("delete").hidden).toBe(true);
  });

  it("counts again when what is shown changes under an open menu, offering nothing until then", async () => {
    const calendar = await boot();
    drafts.delete = ["event-1"];
    await open("delete");
    expect(question("delete").textContent).toContain("Delete 1 draft?");

    drafts.delete = ["event-1", "event-2"];
    calendar.options.datesSet({ view: shownView("timeGridWeek") });
    expect(question("delete").textContent).toBe("Counting drafts…");
    expect(confirm("delete").hidden).toBe(true);

    await settle();
    expect(question("delete").textContent).toContain("Delete 2 drafts?");
  });

  it("closes its drafts menus when the day turns under them", async () => {
    await boot();
    hidden.length = 0;

    application
      .getControllerForElementAndIdentifier(
        document.querySelector('[data-controller="admin-calendar"]'),
        "admin-calendar",
      )
      .dayTurned();

    // only one that has been opened has something to close
    expect(hidden).toHaveLength(1);
  });

  it("asks the server about the dates the form will send, offering nothing until it answers", async () => {
    await boot();
    fetchMock.mockClear();
    drafts.publish = ["event-1"];
    $("publish").dispatchEvent(
      new Event("show.bs.dropdown", { bubbles: true }),
    );
    await Promise.resolve();

    expect(question("publish").textContent).toBe("Counting drafts…");
    expect(confirm("publish").hidden).toBe(true);
    await settle();
    expect(fetchMock.mock.calls.map(([url]) => url)).toEqual([
      "/admin/events/drafts/7?view_start_date=2027-03-14T00%3A00%3A00&view_end_date=2027-03-21T00%3A00%3A00",
    ]);
  });

  it("says how many drafts there are and offers to go on, with no word about any off screen", async () => {
    const calendar = await boot();
    draw(calendar, "event-1");
    draw(calendar, "event-2");
    drafts.publish = ["event-1", "event-2"];
    await open("publish");

    expect(question("publish").textContent).toBe("Publish 2 drafts?");
    expect(confirm("publish").hidden).toBe(false);
  });

  it("uses the singular and the drafts of its own button", async () => {
    const calendar = await boot();
    draw(calendar, "event-1");
    drafts.publish = ["event-1", "event-2"];
    drafts.delete = ["event-1"];
    await open("delete");

    expect(question("delete").textContent).toBe("Delete 1 draft?");
    expect(confirm("delete").hidden).toBe(false);
  });

  it("counts as not on screen each draft the calendar has no element for", async () => {
    const calendar = await boot();
    // a repeating draft drawn twice, one removed again, and elements that are not the draft itself
    draw(calendar, "event-1");
    draw(calendar, "event-1");
    draw(calendar, "event-2").remove();
    draw(calendar, "event-3", { source: "imported" });
    draw(calendar, "event-4", { isMirror: true });
    draw(calendar, "event-5", { into: document.body });
    drafts.publish = ["event-1", "event-2", "event-3", "event-4", "event-5"];
    drafts.delete = ["event-1", "event-2"];

    await open("publish");
    expect(question("publish").textContent).toBe(
      "Publish 5 drafts? 4 drafts are not on screen and are included.",
    );
    await open("delete");
    expect(question("delete").textContent).toBe(
      "Delete 2 drafts? 1 draft is not on screen and is included.",
    );
  });

  it("counts as not on screen a draft drawn as published, taken back since", async () => {
    const calendar = await boot();
    draw(calendar, "event-1", { draft: false });
    drafts.publish = ["event-1"];
    await open("publish");

    expect(question("publish").textContent).toBe(
      "Publish 1 draft? 1 draft is not on screen and is included.",
    );
  });

  it("says there is nothing to act on instead of asking", async () => {
    await boot();
    await open("publish");
    await open("delete");

    expect(question("publish").textContent).toBe(
      "No drafts start in the dates shown. To publish a repeating draft, go to the date it starts on.",
    );
    expect(question("delete").textContent).toBe(
      "No drafts to delete start in the dates shown. Repeating drafts cannot be deleted here.",
    );
    expect(confirm("publish").hidden).toBe(true);
    expect(confirm("delete").hidden).toBe(true);
  });

  it("asks in French, with its plural forms", async () => {
    const calendar = await boot({ lang: "fr" });
    draw(calendar, "event-3");
    drafts.publish = ["event-1"];
    drafts.delete = ["event-1", "event-2", "event-3"];

    await open("publish");
    expect(question("publish").textContent).toBe(
      "Publier 1 brouillon? 1 brouillon n'est pas à l'écran et sera inclus.",
    );
    await open("delete");
    expect(question("delete").textContent).toBe(
      "Supprimer 3 brouillons? 2 brouillons ne sont pas à l'écran et seront inclus.",
    );
    drafts.publish = [];
    drafts.delete = [];
    await open("publish");
    expect(question("publish").textContent).toBe(
      "Aucun brouillon ne commence aux dates affichées. Pour publier un brouillon récurrent, allez à la date où il commence.",
    );
    await open("delete");
    expect(question("delete").textContent).toBe(
      "Aucun brouillon à supprimer ne commence aux dates affichées. Les brouillons récurrents ne peuvent pas être supprimés ici.",
    );
  });

  it("offers nothing when the count cannot be had", async () => {
    await boot();
    stubFetch({ ok: false });
    await open("publish");

    expect(question("publish").textContent).toBe(
      "The drafts could not be counted. Close this menu and try again.",
    );
    expect(confirm("publish").hidden).toBe(true);
  });

  it("takes back an earlier offer while it counts again", async () => {
    await boot();
    drafts.publish = ["event-1"];
    await open("publish");
    expect(confirm("publish").hidden).toBe(false);
    stubFetch({ ok: false });
    await open("publish");

    expect(confirm("publish").hidden).toBe(true);
  });

  // Asks twice, the first answer arriving after the second.
  async function openTwiceAnsweringFirstLast(firstAnswer) {
    let answerFirst;
    const answers = fetchMock.getMockImplementation();
    fetchMock.mockImplementationOnce(
      (url) =>
        new Promise((resolve, reject) => {
          answerFirst = () => firstAnswer({ url, answers, resolve, reject });
        }),
    );
    await open("publish");
    drafts.publish = ["event-1"];
    await open("publish");
    drafts.publish = [];
    await answerFirst();
    await settle();
  }

  it("drops an answer that arrives after a newer question", async () => {
    await boot();
    await openTwiceAnsweringFirstLast(async ({ url, answers, resolve }) =>
      resolve(await answers(url)),
    );

    expect(question("publish").textContent).toBe(
      "Publish 1 draft? 1 draft is not on screen and is included.",
    );
    expect(confirm("publish").hidden).toBe(false);
  });

  it("drops a failure that arrives after a newer question", async () => {
    await boot();
    await openTwiceAnsweringFirstLast(({ reject }) =>
      reject(new TypeError("connection lost")),
    );

    expect(question("publish").textContent).toBe(
      "Publish 1 draft? 1 draft is not on screen and is included.",
    );
    expect(confirm("publish").hidden).toBe(false);
  });

  // Plays FullCalendar's part: its feeds start or finish loading.
  async function loading(calendar, isLoading) {
    calendar.options.loading?.(isLoading);
    await settle();
  }

  it("says the number and offers to go on only once the calendar has loaded", async () => {
    const calendar = await boot();
    drafts.publish = ["event-1"];
    await loading(calendar, true);
    await open("publish");

    expect(question("publish").textContent).toBe("Counting drafts…");
    expect(confirm("publish").hidden).toBe(true);
    draw(calendar, "event-1");
    await loading(calendar, false);
    expect(question("publish").textContent).toBe("Publish 1 draft?");
    expect(confirm("publish").hidden).toBe(false);
  });

  it("writes the open menu again when what is drawn has been loaded again", async () => {
    const calendar = await boot();
    const el = draw(calendar, "event-1");
    drafts.delete = ["event-1"];
    await open("delete");
    el.remove();
    await loading(calendar, false);

    expect(question("delete").textContent).toBe(
      "Delete 1 draft? 1 draft is not on screen and is included.",
    );
  });

  it("writes nothing more in a menu that has been closed", async () => {
    const calendar = await boot();
    drafts.publish = ["event-1"];
    await loading(calendar, true);
    await open("publish");
    $("publish").dispatchEvent(
      new Event("hide.bs.dropdown", { bubbles: true }),
    );
    await loading(calendar, false);

    expect(question("publish").textContent).toBe("Counting drafts…");
    expect(confirm("publish").hidden).toBe(true);
  });

  it("keeps the open menu when the other one closes", async () => {
    const calendar = await boot();
    drafts.delete = ["event-1"];
    await loading(calendar, true);
    await open("delete");
    $("publish").dispatchEvent(
      new Event("hide.bs.dropdown", { bubbles: true }),
    );
    await loading(calendar, false);

    expect(question("delete").textContent).toBe(
      "Delete 1 draft? 1 draft is not on screen and is included.",
    );
  });

  it("keeps saying the count failed when the calendar finishes loading", async () => {
    const calendar = await boot();
    stubFetch({ ok: false });
    await open("publish");
    await loading(calendar, false);

    expect(question("publish").textContent).toBe(
      "The drafts could not be counted. Close this menu and try again.",
    );
    expect(confirm("publish").hidden).toBe(true);
  });

  it("counts again for the open menu after a dialog saved", async () => {
    const calendar = await boot();
    draw(calendar, "event-1");
    drafts.delete = ["event-1"];
    await open("delete");
    let answer;
    const answers = fetchMock.getMockImplementation();
    fetchMock.mockImplementation((url) =>
      url.startsWith("/admin/events/drafts/")
        ? new Promise((resolve) => (answer = () => resolve(answers(url))))
        : answers(url),
    );
    drafts.delete = ["event-1", "event-2"];

    document.body.insertAdjacentHTML(
      "beforeend",
      `<span data-controller="calendar-saved" data-calendar-saved-admin-calendar-outlet="[data-controller~=admin-calendar]"></span>`,
    );
    await loading(calendar, true);
    draw(calendar, "event-2");
    await loading(calendar, false);
    expect(question("delete").textContent).toBe("Counting drafts…");
    expect(confirm("delete").hidden).toBe(true);
    answer();
    await settle();

    expect(question("delete").textContent).toBe("Delete 2 drafts?");
    expect(confirm("delete").hidden).toBe(false);
  });
});

// The new look, in the week view: Bob is away 10:00 to 11:00 on Monday, Ann 10:30 to 11:00 and all that day.
describe("the new look", () => {
  const allDay = {
    id: "ext@2",
    title: "🚫 Ann - Holiday",
    start: "2027-03-15",
    end: "2027-03-16",
    allDay: true,
    extendedProps: { name: "Ann", title: "Holiday" },
  };
  // happy-dom has none, and the new look asks for them
  const elements = /** @type {any} */ (HTMLElement.prototype);
  beforeEach(() => {
    elements.showPopover = () => {};
    onTestFinished(() => delete elements.showPopover);
    const [bob, ann] = staff.map(({ unavailabilities }) => unavailabilities);
    const [first] = ann;
    ann.splice(
      0,
      1,
      {
        ...first,
        start: "2027-03-15T10:30:00-04:00",
        end: "2027-03-15T11:00:00-04:00",
      },
      allDay,
    );
    const { end } = bob[0];
    onTestFinished(() => {
      ann.splice(0, 2, first);
      bob[0].end = end;
    });
  });

  async function show(calendar, type) {
    calendar.view.type = type;
    calendar.options.datesSet({ view: shownView(type) });
    calendar.askAll(WEEK);
    await settle();
  }
  async function week(options) {
    const calendar = await boot({ newLook: true, ...options });
    await show(calendar, "timeGridWeek");
    return calendar;
  }
  const pieces = (calendar) =>
    calendar.drawn.unavailabilities.filter((row) => row.extendedProps.away);
  const shown = (calendar) =>
    pieces(calendar).map((row) => [
      row.start,
      row.end,
      row.extendedProps.away.count,
    ]);
  // The controller of the page, for what the phone asks of it.
  const controller = () =>
    application.getControllerForElementAndIdentifier(
      document.querySelector('[data-controller="admin-calendar"]'),
      "admin-calendar",
    );

  it("takes the phone's layout with the new look only, and brings its head into view", async () => {
    const narrow = Object.assign(new EventTarget(), { matches: true });
    const media = window.matchMedia;
    window.matchMedia = () => narrow;
    onTestFinished(() => (window.matchMedia = media));
    const scrolled = vi.spyOn(window, "scrollTo");

    const calendar = await boot({ newLook: true, head: true, asked: false });

    const root = document.querySelector('[data-controller="admin-calendar"]');
    expect(root.classList.contains("calendar-phone")).toBe(true);
    expect(calendar.options.initialView).toBe("timeGridDay");
    expect(scrolled).toHaveBeenLastCalledWith({
      top: -8,
      behavior: "instant",
    });

    application.stop();
    const old = await boot({ head: true });
    expect(old.options.initialView).toBe("timeGridWeek");
  });

  it("on a phone gives the hours of the week shown, whichever view is on", async () => {
    const narrow = Object.assign(new EventTarget(), { matches: true });
    const media = window.matchMedia;
    window.matchMedia = () => narrow;
    onTestFinished(() => (window.matchMedia = media));
    const calendar = await boot({ newLook: true, head: true, asked: false });
    calendar.getDate = () => new Date("2027-03-16T00:00:00Z");
    calendar.changeView = () => {};
    calendar.view = {
      type: "timeGridDay",
      activeStart: new Date("2027-03-16T00:00:00Z"),
      activeEnd: new Date("2027-03-17T00:00:00Z"),
    };
    calendar.options.eventsSet([
      {
        start: new Date("2027-03-19T13:00:00Z"),
        end: new Date("2027-03-19T15:00:00Z"),
        extendedProps: { assignedUsers: [{ id: 5 }], hours: 2 },
      },
    ]);

    expect(document.querySelector("[data-user-id]").textContent).toBe("2 hrs");
  });

  it("draws the day as the week, and lists the events with who is away", async () => {
    const calendar = await week();
    const { views } = calendar.options;
    expect(views.timeGridDay).toBe(views.timeGridWeek);

    await show(calendar, "listWeek");

    expect(pieces(calendar)).toEqual([]);
    const rows = calendar.drawn.unavailabilities;
    expect(rows.map((row) => row.display)).toEqual(rows.map(() => "none"));
    const label = (startStr, endStr) =>
      controller().listEntry({ startStr, endStr, allDay: false, extendedProps })
        .away;
    const extendedProps = {};
    expect(label("2027-03-15T10:30:00", "2027-03-15T11:00:00")).toBe("2 away");
    expect(label("2027-03-20T02:00:00", "2027-03-20T03:00:00")).toBe("");
  });

  it("says of a row its title, the people by name and whether it opens", async () => {
    await week();
    const times = {
      startStr: "2027-03-16T09:00:00",
      endStr: "2027-03-16T10:00:00",
    };
    const event = {
      ...times,
      title: "Shift for Bo",
      extendedProps: {
        titleAlone: "Shift",
        eventType: "shift",
        assignedUsers: [
          { id: 5, name: "Bo Lee" },
          { id: 0 },
          { id: null, name: null },
        ],
      },
    };

    expect(controller().listEntry(event)).toEqual({
      title: "Shift",
      detail: "Bo Lee, Unassigned",
      away: "",
      opens: true,
    });
    expect(
      controller().listEntry({
        ...times,
        title: "Outside",
        extendedProps: {},
      }),
    ).toEqual({ title: "Outside", detail: "", away: "", opens: false });
  });

  it("names its dialog as what a chosen time opens", async () => {
    await boot({ newLook: true });

    expect(controller().formElement()).toBe($("eventModal"));
  });

  const drawing = (calendar) => calendar.options.views.timeGridWeek;
  const button = (calendar, { allDay, extendedProps }) =>
    drawing(calendar)
      .eventContent({ event: { allDay: Boolean(allDay), extendedProps } })
      .domNodes[0].querySelector("button");
  const mounted = (calendar, event) => {
    const el = document.createElement("div");
    drawing(calendar).eventDidMount({
      el,
      event: { title: "", ...event },
      timeText: "",
    });
    return el;
  };

  it("counts who is away in the week view from the rows it has, and draws each again in the month view", async () => {
    const calendar = await week();

    expect(fetchMock).toHaveBeenCalledTimes(3);
    expect(shown(calendar)).toEqual([
      ["2027-03-15T07:00:00", "2027-03-15T10:00:00", 1],
      ["2027-03-15T10:00:00", "2027-03-15T11:00:00", 2],
      ["2027-03-15T11:00:00", "2027-03-15T22:00:00", 1],
      ["2027-03-15", undefined, 1],
    ]);

    await show(calendar, "dayGridMonth");
    expect(pieces(calendar)).toEqual([]);
    expect(
      calendar.drawn.unavailabilities.map((row) => [row.title, row.display]),
    ).toEqual([
      ["🚫 Bob - Busy (Admin)", undefined],
      ["🚫 Ann - Away", undefined],
      ["🚫 Ann - Holiday", undefined],
    ]);
  });

  it("asks its sources again when the view changes, for they make other rows then", async () => {
    const calendar = await boot({ newLook: true });
    expect(calendar.options.lazyFetching).toBe(false);
    expect((await boot()).options).not.toHaveProperty("lazyFetching");
  });

  it("keeps the old look in a browser without popovers", async () => {
    delete elements.showPopover;
    const calendar = await boot({ newLook: true });

    expect(calendar.options).not.toHaveProperty("views");
    expect(document.querySelector(".new-look")).toBeNull();
  });

  it("counts within the hours the calendar shows and the dates it asks for", async () => {
    staff[0].unavailabilities[0].end = "9999-12-31T11:00:00-05:00";
    const calendar = await week();
    calendar.options.slotMinTime = "10:15:00";
    calendar.options.slotMaxTime = "10:45:00";
    calendar.ask("unavailabilities", {
      startStr: "2027-03-16T00:00:00",
      endStr: "2027-03-18T00:00:00",
    });
    await settle();

    expect(shown(calendar)).toEqual([
      ["2027-03-16T10:15:00", "2027-03-16T10:45:00", 1],
      ["2027-03-17T10:15:00", "2027-03-17T10:45:00", 1],
      // the entry has no end in sight, so both days are whole ones
      ["2027-03-16", undefined, 1],
      ["2027-03-17", undefined, 1],
    ]);
  });

  it("ends each list with who may be missing from it, unless their box is unticked", async () => {
    staff.push({
      id: 9,
      name: "Dana D.",
      color: "#000",
      unreadableCalendars: 1,
      unavailabilities: [],
    });
    onTestFinished(() => staff.pop());
    const calendar = await week();
    const lines = () =>
      pieces(calendar).map(
        (piece) =>
          button(calendar, piece)
            .closest(".away")
            .querySelector(".away-not-counted")?.textContent,
      );
    const line =
      "Not counted: Dana D., who has a linked calendar that cannot be read.";
    expect(lines()).toEqual([line, line, line, line]);
    // each list is described by its own last line
    const described = pieces(calendar).map((piece) => {
      const list = button(calendar, piece)
        .closest(".away")
        .querySelector(".away-list");
      const id = list.getAttribute("aria-describedby");
      expect(list.querySelector(".away-not-counted").id).toBe(id);
      return id;
    });
    expect(new Set(described).size).toBe(4);

    $("checkbox-5").insertAdjacentHTML(
      "afterend",
      box("staff", "checkbox-9", 9, "toggleStaff", { checked: false }),
    );
    await click("checkbox-9");
    $("checkbox-9").checked = false;
    await click("checkbox-5");
    expect(lines().filter(Boolean)).toEqual([]);
  });

  it("does not count unticked staff", async () => {
    const calendar = await week({ hidden: { hidden_staff: ["6"] } });

    expect(shown(calendar).map((piece) => piece[2])).toEqual([1, 1]);
    await click("checkbox-5");
    expect(pieces(calendar)).toEqual([]);
  });

  it("says nothing when the feed answers after the page was left", async () => {
    const calendar = await week();
    fetchMock.mockImplementationOnce(async () => {
      document.body.innerHTML = "";
      await settle();
      return { ok: true, status: 200, json: async () => staff };
    });
    calendar.ask("unavailabilities", {
      startStr: "2027-03-21T00:00:00",
      endStr: "2027-03-28T00:00:00",
    });
    await settle();
    await settle();

    expect(calendar.destroyed).toBe(true);
    expect(calendar.failed.unavailabilities).toBeUndefined();
  });

  it("names each piece in the page's language, and in the browser's on a page that names none", async () => {
    const calendar = await week({ lang: "fr" });
    const [first, , , day] = pieces(calendar);
    const name = (piece) => button(calendar, piece).getAttribute("aria-label");

    expect(name(first)).toBe("1 personne absente long, de 07:00 à 10:00");
    expect(name(day)).toBe("1 absence long, toute la journée");
    document.documentElement.lang = "";
    expect(name(first)).toBe("1 personne absente long, de 07:00 à 10:00");
  });

  it("tints a piece, which gets no tooltip", async () => {
    const calendar = await week();
    const piece = mounted(calendar, pieces(calendar)[1]);

    expect(piece.style.getPropertyValue("--away-share")).toBe("31%");
    expect(tooltips).toHaveLength(0);
  });

  const pick = (id) =>
    document
      .querySelector("[data-controller=admin-calendar]")
      .dispatchEvent(new CustomEvent("away-list:pick", { detail: { id } }));

  it("offers the staff view, and opens in it when the address names it", async () => {
    const calendar = await boot({
      newLook: true,
      url: "http://localhost/admin/calendar?view=staff",
    });

    expect(calendar.options.initialView).toBe("staffWeek");
    expect(calendar.options.headerToolbar.right).toBe(
      "toggleWeekends timeGridWeek,dayGridMonth,staffWeek",
    );
    expect(calendar.options.buttonText).toEqual({ staffWeek: "Staff" });
    expect(calendar.options.plugins.map(({ name }) => name)).toContain(
      "staffView",
    );
  });

  it("has no staff view without the new look, whatever the address says", async () => {
    const calendar = await boot({
      url: "http://localhost/admin/calendar?view=staff",
    });

    expect(calendar.options.initialView).toBe("timeGridWeek");
    expect(calendar.options.headerToolbar.right).toBe(
      "toggleWeekends timeGridWeek,dayGridMonth",
    );
  });

  describe("the shifts in other spaces", () => {
    const kept = (calendar) =>
      calendar.drawn.elsewhere.map((row) => row.extendedProps.elsewhere.userId);
    const asked = () =>
      fetchMock.mock.calls.filter(([url]) => url.includes("elsewhere_json"))
        .length;

    it("are asked for only in the staff view, with each range it shows", async () => {
      const calendar = await week();
      expect(calendar.drawn.elsewhere).toEqual([]);
      expect(asked()).toBe(0);

      await show(calendar, "staffWeek");

      expect(asked()).toBe(1);
      expect(kept(calendar)).toEqual([5, 6]);
    });

    it("go with the person's staff events box", async () => {
      const calendar = await week();
      await show(calendar, "staffWeek");

      await click("checkbox-events-5");
      expect(kept(calendar)).toEqual([6]);

      await click("checkbox-all-events");
      expect(kept(calendar)).toEqual([5, 6]);
      expect(asked()).toBe(1);
    });

    it("are asked again after a save, which can move an event between spaces", async () => {
      const calendar = await week();
      await show(calendar, "staffWeek");

      document.body.insertAdjacentHTML(
        "beforeend",
        `<span data-controller="calendar-saved" data-calendar-saved-admin-calendar-outlet="[data-controller~=admin-calendar]"></span>`,
      );
      await settle();

      expect(asked()).toBe(2);
    });

    it("are told of when they could not be loaded", async () => {
      const calendar = await week();
      await show(calendar, "staffWeek");

      calendar.source("elsewhere").failure(new Error("500"));

      expect($("failures").textContent).toBe(
        "Events in other spaces could not be loaded. Try reloading the page.",
      );
    });

    // the week view does not use them, so their failure says nothing there
    it("say nothing when they fail after the staff view was left", async () => {
      const calendar = await week();
      let fail;
      fetchMock.mockImplementationOnce(
        () => new Promise((_, reject) => (fail = reject)),
      );
      const source = calendar.source("elsewhere");
      const told = { success: vi.fn(), failure: vi.fn() };
      calendar.view.type = "staffWeek";
      source.events(WEEK, told.success, told.failure);
      await settle();
      calendar.view.type = "timeGridWeek";

      fail(new Error("offline"));
      await settle();

      expect(told.failure).not.toHaveBeenCalled();
      expect(told.success).toHaveBeenCalledWith([]);
    });

    // the staff view leaves a weekend out only when the feeds have nothing on it
    it("are held with the other rows, whatever the filters hide", async () => {
      const calendar = await week({
        hidden: { hidden_staff: ["5", "6"], hidden_staff_events: ["5", "6"] },
      });
      await show(calendar, "staffWeek");
      const page = application.getControllerForElementAndIdentifier(
        document.querySelector("[data-controller=admin-calendar]"),
        "admin-calendar",
      );

      expect(kept(calendar)).toEqual([]);
      expect(page.rowsByFeed.elsewhere.rows).toHaveLength(2);
      expect(page.rowsByFeed.events.rows).toHaveLength(5);
      expect(page.rowsByFeed.unavailabilities.rows).toHaveLength(3);
    });

    it("are no source of the old look", async () => {
      const calendar = await boot();

      expect(calendar.source("elsewhere")).toBeUndefined();
    });
  });

  it("gives a row of the staff view the hours of the sidebar", async () => {
    await week();
    const element = document.querySelector("[data-controller=admin-calendar]");
    const page = application.getControllerForElementAndIdentifier(
      element,
      "admin-calendar",
    );
    page.calendar.view.activeStart = new Date("2027-03-14T00:00:00Z");
    page.calendar.view.activeEnd = new Date("2027-03-21T00:00:00Z");
    page.calendar.getEvents = () => [
      {
        start: new Date("2027-03-15T09:00:00Z"),
        end: new Date("2027-03-15T10:30:00Z"),
        extendedProps: { hours: 1.5, assignedUsers: [{ id: 7 }] },
      },
    ];

    expect(page.staffHours()("7")).toBe("1.5 hrs");
    expect(page.staffHours()("8")).toBe("0 hrs");
  });

  it("tells the staff view when the feeds have answered, so it may say who is free", async () => {
    const calendar = await week();
    const element = document.querySelector("[data-controller=admin-calendar]");
    element.dataset.adminCalendarStaffValue = JSON.stringify([
      { id: 6, name: "Bob", color: "#0f0" },
    ]);
    const { views } = calendar.options.plugins.find(
      ({ name }) => name === "staffView",
    );
    calendar.options.loading(true);
    await settle();
    const [root] = views.staffWeek.content({
      eventStore: { defs: {}, instances: {} },
      dateProfile: {
        activeRange: {
          start: new Date("2027-03-14T00:00:00Z"),
          end: new Date("2027-03-21T00:00:00Z"),
        },
      },
    }).domNodes;
    await settle();

    expect(root.querySelector("[data-free]").hidden).toBe(true);
    calendar.options.loading(false);
    await settle();
    expect(root.querySelector("[data-free]").hidden).toBe(false);
  });

  it("opens a picked row as a click on it would, and nothing for a press on the piece", async () => {
    const calendar = await week();
    pick("99");
    expect(eventClick).not.toHaveBeenCalled();

    pick(staff[0].unavailabilities[0].id);
    expect(eventClick).toHaveBeenCalledTimes(1);
    expect(eventClick.mock.calls[0][0].extendedProps.recordId).toBe(11);
    // the dialog opens nothing without a type
    expect(pieces(calendar)[0].extendedProps).not.toHaveProperty("eventType");
  });

  it("opens the row picked, though the calendar holds other rows by then", async () => {
    const calendar = await week();
    const { id } = staff[0].unavailabilities[0];
    const another = { id: "3", extendedProps: { recordId: 3 } };
    // an outside calendar picks its own ids, a person's own one too
    const outside = { id, extendedProps: {} };
    const { unavailabilities } = calendar.drawn;

    calendar.drawn = {
      imported: [outside],
      unavailabilities: [another, outside, ...unavailabilities],
    };
    pick(id);
    expect(eventClick.mock.calls[0][0].extendedProps.recordId).toBe(11);

    calendar.drawn = {
      imported: [outside],
      unavailabilities: [another, outside],
    };
    pick(id);
    expect(eventClick).toHaveBeenCalledTimes(1);
  });

  it("draws an event of the week muted, with its lines and a tooltip, and finds its drafts", async () => {
    drafts = { publish: ["event-1", "event-2"], delete: [] };
    const calendar = await week();
    const event = {
      id: "event-1",
      title: "✎ Shift for Ann Lee",
      source: { id: "events" },
      backgroundColor: "",
      extendedProps: {
        draft: true,
        titleAlone: "✎ Shift",
        background:
          "linear-gradient(to right, #f00 0%, #f00 100%); opacity: 0.8;",
        assignedUsers: [{ id: 0, name: "Unassigned" }],
      },
    };
    const { domNodes } = drawing(calendar).eventContent({
      event,
      timeText: "9:00 – 11:00",
    });
    const el = mounted(calendar, event);
    calendar.el.append(el);

    expect(domNodes.map((node) => node.textContent)).toEqual([
      "✎ Shift",
      "9:00 – 11:00",
      "Unassigned",
    ]);
    expect(el.dataset.muted).toBe("draft");
    expect(tooltips.at(-1).options.title.textContent).toBe(
      "✎ Shift · Unassigned",
    );
    expect(el.dataset.eventId).toBe("event-1");
  });

  it("changes nothing for those who do not have it", async () => {
    const calendar = await boot();
    await show(calendar, "timeGridWeek");

    expect(pieces(calendar)).toEqual([]);
    expect(calendar.drawn.unavailabilities.some((row) => row.display)).toBe(
      false,
    );
    expect(calendar.options).not.toHaveProperty("views");
    expect(calendar.options).not.toHaveProperty("defaultRangeSeparator");
  });
});

describe("linked calendars that could not be read", () => {
  const signs = () =>
    ["unreadable-5", "unreadable-6", "unreadable-cal3"].map(
      (id) => !$(id).hidden,
    );
  // Ann's linked calendar and one imported calendar cannot be read, or can.
  function answer(unreadable) {
    const answers = fetchMock.getMockImplementation();
    fetchMock.mockImplementation(async (url) => {
      const response = await answers(url);
      const body = await response.json();
      if (url.includes("unavailabilities_json")) {
        body[1].unreadableCalendars = unreadable ? 1 : 0;
      } else if (url.includes("imported_calendars_json") && unreadable) {
        body.push({ id: "cal3", color: "#000", events: [], unreadable: true });
      }
      return { ...response, json: async () => body };
    });
  }

  it("shows the signs when a feed says so and takes them away when a later answer is fine", async () => {
    const answers = fetchMock.getMockImplementation();
    answer(true);
    const calendar = await boot();
    expect(signs()).toEqual([true, false, true]);

    fetchMock.mockImplementation(answers);
    answer(false);
    closed.length = 0;
    calendar.askAll({
      startStr: "2027-04-04T00:00:00",
      endStr: "2027-04-11T00:00:00",
    });
    await settle();
    expect(signs()).toEqual([false, false, false]);
    // and closes a tooltip open on a sign it takes away
    expect(closed).toContain("unreadable-5");
  });

  it("keeps the signs while a feed fails", async () => {
    answer(true);
    const calendar = await boot();
    stubFetch({ ok: false });
    calendar.askAll({
      startStr: "2027-04-04T00:00:00",
      endStr: "2027-04-11T00:00:00",
    });
    await settle();

    expect(signs()).toEqual([true, false, true]);
  });

  it("asks a feed that failed again at the next change of view, and no other", async () => {
    stubFetch({ ok: false });
    const calendar = await boot();
    const failures = () => $("failures").children.length;
    calendar.options.eventSources.forEach((source) =>
      source.id === "events" ? source.failure() : source.success(),
    );
    expect(failures()).toBe(1);
    stubFetch();
    calendar.options.datesSet({ view: shownView("timeGridWeek") });
    await settle();

    expect(fetchMock.mock.calls.map(([url]) => url.split("?")[0])).toEqual([
      "/admin/events/json/7",
    ]);
  });
});
