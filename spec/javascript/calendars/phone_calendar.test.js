// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import {
  PhoneCalendar,
  oneHourOn,
} from "../../../app/javascript/src/phone_calendar.js";
import {
  keptInAddress,
  openingView,
} from "../../../app/javascript/src/calendar_address.js";

// Wednesday 2026-12-23, noon and a quarter in Toronto.
beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date", "setTimeout", "clearTimeout"] });
  vi.setSystemTime(new Date("2026-12-23T17:15:00Z"));
  window.history.replaceState(null, "", "/calendar");
});

afterEach(() => vi.useRealTimers());

const address = () => window.location.search;
const PHONE_VIEWS = {
  timeGridDay: {},
  listWeek: {},
  staffDay: {},
  staffWeek: {},
};
const open = (search) => window.history.replaceState(null, "", search);

describe("the view a calendar opens in", () => {
  it.each([
    ["", "timeGridDay", "timeGridWeek"],
    ["?view=week", "timeGridDay", "timeGridWeek"],
    ["?view=month", "timeGridDay", "dayGridMonth"],
    ["?view=day", "timeGridDay", "timeGridWeek"],
    ["?view=list", "listWeek", "timeGridWeek"],
    ["?view=staff", "staffDay", "staffWeek"],
    ["?view=staffday", "staffDay", "staffWeek"],
  ])("opens %s as %s on a phone and %s elsewhere", (search, phone, wide) => {
    open(`/calendar${search}`);

    expect(openingView(true, "timeGridWeek", PHONE_VIEWS)).toBe(phone);
    expect(openingView(false, "timeGridWeek", PHONE_VIEWS)).toBe(wide);
    expect(
      keptInAddress({ initialView: "timeGridWeek", views: PHONE_VIEWS }, true)
        .initialView,
    ).toBe(phone);
  });

  // a view a calendar does not have is not opened, whatever the address says
  it("opens only a view the calendar has", () => {
    open("/calendar?view=list");

    expect(openingView(true, "timeGridWeek", {})).toBe("timeGridDay");
    expect(openingView(false, "dayGridMonth", {})).toBe("timeGridWeek");
  });

  it("writes nothing for a phone's views by itself", () => {
    open("/calendar?view=month&date=2027-03-16");
    const datesSet = vi.fn();
    const options = keptInAddress(
      { initialView: "timeGridWeek", datesSet },
      true,
    );

    options.datesSet({ view: { type: "timeGridDay" } });
    options.datesSet({ view: { type: "listWeek" } });

    expect(datesSet).toHaveBeenCalledTimes(2);
    expect(address()).toBe("?view=month&date=2027-03-16");
  });

  it("writes nothing while the window crosses the border", () => {
    open("/calendar?view=list&date=2027-03-16");
    const options = keptInAddress(
      { initialView: "timeGridWeek" },
      true,
      () => true,
    );

    options.datesSet({ view: { type: "timeGridWeek" } });

    expect(address()).toBe("?view=list&date=2027-03-16");
  });
});

describe("what a tap chooses", () => {
  it("is an hour, or a whole day, over midnight and a month's end", () => {
    expect(oneHourOn("2027-03-16T15:30:00", false)).toBe("2027-03-16T16:30:00");
    expect(oneHourOn("2027-03-31T23:30:00", false)).toBe("2027-04-01T00:30:00");
    expect(oneHourOn("2027-03-31", true)).toBe("2027-04-01");
  });
});

// A calendar that records what is asked of it.
function fakeCalendar(options = {}) {
  const calendar = {
    options: {
      headerToolbar: { left: "prev" },
      weekends: false,
      slotEventOverlap: true,
      height: "80vh",
      ...options,
    },
    date: new Date("2027-03-16T00:00:00Z"),
    type: "timeGridDay",
    asked: [],
    getOption: (name) => calendar.options[name],
    setOption: (name, value) => {
      calendar.options[name] = value;
      if (name === "weekends") calendar.asked.push(`weekends ${value}`);
    },
    getDate: () => calendar.date,
    gotoDate: (date) => (calendar.date = new Date(`${date}T00:00:00Z`)),
    incrementDate: ({ weeks }) =>
      (calendar.date = new Date(+calendar.date + weeks * 7 * 86400000)),
    unselect: () => calendar.asked.push("unselect"),
    changeView: (type, date) => {
      if (date) calendar.gotoDate(date);
      calendar.type = type;
      calendar.asked.push(type);
    },
    refetchEvents: () => calendar.asked.push("refetch"),
    get view() {
      return {
        type: calendar.type,
        calendar,
        currentStart: calendar.date,
        currentEnd: calendar.date,
      };
    },
  };
  return calendar;
}

// The window's width, which the test crosses.
function media(matches) {
  const list = new EventTarget();
  list.matches = matches;
  list.cross = (now) => {
    list.matches = now;
    list.dispatchEvent(new Event("change"));
  };
  window.matchMedia = () => list;
  return list;
}

function fakePage(extra = {}) {
  document.body.innerHTML = `<div id="page"><div id="head"><h2 data-calendar-phone-head-target="month"></h2><button data-calendar-phone-action></button></div><div id="calendar">
    <table><tbody><tr class="fc-list-day" data-date="2027-03-17"></tr></tbody></table></div><div id="dialog"></div></div>`;
  return {
    element: document.getElementById("page"),
    calendarTarget: document.getElementById("calendar"),
    phoneHeadTarget: document.getElementById("head"),
    listEntry: (event) => ({ title: event.title }),
    phoneToolbar: () => false,
    formElement: () => document.getElementById("dialog"),
    ...extra,
  };
}

const head = () => ({ ...document.getElementById("head").dataset });

function started(matches, extra, options) {
  const list = media(matches);
  const page = fakePage(extra);
  const phone = new PhoneCalendar(page);
  const calendar = fakeCalendar(options);
  // the page's options come first, as in the frame's controller
  phone.options({ initialView: "timeGridWeek" });
  phone.start(calendar);
  return { list, page, phone, calendar };
}

describe("the calendar of a narrow window", () => {
  it("takes the toolbar off, shows weekends and lays events side by side, and gives all back", () => {
    const { list, page, calendar } = started(true);

    expect(page.element.classList.contains("calendar-phone")).toBe(true);
    expect(calendar.options.headerToolbar).toBe(false);
    expect(calendar.options.weekends).toBe(true);
    expect(calendar.options.slotEventOverlap).toBe(false);

    calendar.asked.length = 0;
    list.cross(false);
    expect(page.element.classList.contains("calendar-phone")).toBe(false);
    expect(calendar.options.headerToolbar).toEqual({ left: "prev" });
    expect(calendar.options.weekends).toBe(false);
    expect(calendar.options.slotEventOverlap).toBe(true);
    // the view first, so that a hidden day shown is not left for the next one
    expect(calendar.asked).toEqual([
      "timeGridWeek",
      "weekends false",
      "refetch",
    ]);

    open("/calendar?view=list");
    calendar.asked.length = 0;
    list.cross(true);
    expect(calendar.options.weekends).toBe(true);
    expect(calendar.options.height).toBe("auto");
    expect(calendar.asked.at(-1)).toBe("listWeek");
    expect(address()).toBe("?view=list");
  });

  it("keeps what is shown while it prints, on paper narrower than a phone's border", () => {
    const { list, calendar, page, phone } = started(false);

    window.dispatchEvent(new Event("beforeprint"));
    list.cross(true);
    window.dispatchEvent(new Event("afterprint"));
    list.cross(false);

    expect(calendar.asked).toEqual([]);
    expect(page.element.classList.contains("calendar-phone")).toBe(false);

    list.cross(true);
    expect(calendar.asked.at(-1)).toBe("timeGridDay");
    phone.stop();
  });

  it("says it is turning only while it does", () => {
    const { list, phone, calendar } = started(true);
    const turning = [];
    calendar.changeView = () => turning.push(phone.turning);

    list.cross(false);
    list.cross(true);

    expect(turning).toEqual([true, true]);
    expect(phone.turning).toBe(false);
  });

  it("leaves a wide window's calendar alone, and stops listening", () => {
    const { list, phone, calendar, page } = started(false);

    expect(calendar.options.headerToolbar).toEqual({ left: "prev" });
    expect(page.element.classList.contains("calendar-phone")).toBe(false);

    phone.stop();
    list.cross(true);
    expect(calendar.asked).toEqual([]);
  });

  it("keeps what the page's toolbar leaves", () => {
    const toolbar = { left: "", center: "toggleOthersShifts", right: "" };
    const { calendar } = started(true, { phoneToolbar: () => toolbar });

    expect(calendar.options.headerToolbar).toBe(toolbar);
  });

  it("goes where the head says, keeps the address and tells the head", () => {
    const { page, phone, calendar } = started(true);
    const day = page.calendarTarget.querySelector(".fc-list-day");
    day.scrollIntoView = vi.fn();

    phone.choose({ date: "2027-03-17" });
    expect(address()).toBe("?date=2027-03-17");
    expect(head()).toEqual({
      calendarPhoneHeadDayValue: "2027-03-17",
      calendarPhoneHeadViewValue: "timeGridDay",
      calendarPhoneHeadTodayValue: "2026-12-23",
    });
    expect(day.scrollIntoView).toHaveBeenCalledWith({ block: "start" });

    phone.choose({ weeks: -1 });
    expect(address()).toBe("?date=2027-03-10");

    phone.choose({ view: "listWeek" });
    expect(address()).toBe("?date=2027-03-10&view=list");
    expect(calendar.options.height).toBe("auto");

    phone.choose({ view: "timeGridDay" });
    expect(address()).toBe("?date=2027-03-10");
    expect(calendar.options.height).toBe("80vh");

    phone.choose({ today: true });
    expect(address()).toBe("");
    expect(head().calendarPhoneHeadDayValue).toBe("2026-12-23");
  });
});

describe("the feeds of a phone", () => {
  const asked = (start) => ({
    start: new Date(start),
    end: new Date(start),
    startStr: start,
    endStr: start,
  });

  it("are asked for the week of the day shown, and for what is shown on a wider window", () => {
    const { list, phone } = started(true);
    const events = vi.fn();
    const source = { id: "events", events };
    const options = phone.options({ eventSources: [source] });
    const info = asked("2027-03-16T00:00:00Z");

    options.eventSources[0].events(info, "success", "failure");
    expect(options.eventSources[0].id).toBe("events");
    expect(events).toHaveBeenLastCalledWith(
      {
        start: new Date("2027-03-14T00:00:00Z"),
        end: new Date("2027-03-21T00:00:00Z"),
        startStr: "2027-03-14T00:00:00Z",
        endStr: "2027-03-21T00:00:00Z",
      },
      "success",
      "failure",
    );

    list.matches = false;
    options.eventSources[0].events(info);
    expect(events).toHaveBeenLastCalledWith(info);
  });

  it("are a single one too, and none where the page has none", () => {
    const { phone } = started(true);
    const events = vi.fn();

    phone.options({ events: { events } }).events.events(asked("2027-03-20"));
    expect(events.mock.lastCall[0].startStr).toBe("2027-03-14T00:00:00");

    const options = phone.options({});
    expect("events" in options || "eventSources" in options).toBe(false);
  });
});

describe("a time chosen", () => {
  const press = (page, x = 100, y = 100) =>
    page.calendarTarget.dispatchEvent(
      new MouseEvent("pointerdown", { clientX: x, clientY: y }),
    );
  const lifted = (target, { x = 100, y = 100, others = [] } = {}) => ({
    type: "touchend",
    target,
    touches: others,
    changedTouches: [{ clientX: x, clientY: y }],
  });
  const tap = (jsEvent) => ({
    dateStr: "2027-03-16T15:00:00",
    allDay: false,
    view: "view",
    jsEvent,
  });

  const selectable = (matches = true) => {
    const select = vi.fn(() =>
      document
        .getElementById("dialog")
        .dispatchEvent(new Event("show.bs.modal")),
    );
    const made = started(matches);
    const options = made.phone.options({ select });
    return { ...made, select, options };
  };

  it("by a finger that stayed put is an hour", () => {
    const { select, options, page } = selectable();
    press(page);
    options.dateClick(tap(lifted(page.calendarTarget, { x: 106, y: 108 })));

    expect(select).toHaveBeenCalledExactlyOnceWith({
      startStr: "2027-03-16T15:00:00",
      endStr: "2027-03-16T16:00:00",
      allDay: false,
      view: "view",
    });
  });

  it.each([
    ["moved", { x: 111 }],
    ["left another finger down", { others: [{}] }],
  ])("is none when the finger %s", (_, how) => {
    const { select, options, page } = selectable();
    press(page);
    options.dateClick(tap(lifted(page.calendarTarget, how)));

    expect(select).not.toHaveBeenCalled();
  });

  it("is none by a mouse, on a wide window or on the away bar", () => {
    const { select, options, page, list } = selectable();
    page.calendarTarget.insertAdjacentHTML(
      "beforeend",
      '<div class="away"><b></b></div>',
    );
    press(page);
    options.dateClick(tap({ type: "mouseup", target: page.calendarTarget }));
    options.dateClick(tap(lifted(page.calendarTarget.querySelector("b"))));
    list.matches = false;
    options.dateClick(tap(lifted(page.calendarTarget)));

    expect(select).not.toHaveBeenCalled();
  });

  it.each([
    ["an away list", '<button class="away-button" aria-expanded="true">'],
    ["a drafts menu", '<div class="dropdown-menu show">'],
  ])("is none from the tap that closes %s", (_, open) => {
    const { select, options, page } = selectable();
    page.element.insertAdjacentHTML("beforeend", open);
    press(page);
    options.dateClick(tap(lifted(page.calendarTarget)));

    expect(select).not.toHaveBeenCalled();
  });

  // FullCalendar reports a held drag before the tap that ends it.
  it("by a held drag is what was dragged, and not an hour after it", () => {
    const { select, options, page } = selectable();
    press(page);
    options.select("dragged");
    options.dateClick(tap(lifted(page.calendarTarget)));

    expect(select).toHaveBeenCalledExactlyOnceWith("dragged");

    press(page);
    options.dateClick(tap(lifted(page.calendarTarget)));
    expect(select).toHaveBeenCalledTimes(2);
  });

  it("gives the head's button the focus when its form closes, on a phone only", () => {
    const { options, page, list } = selectable();
    const action = page.phoneHeadTarget.querySelector("button");
    const close = () =>
      document
        .getElementById("dialog")
        .dispatchEvent(new Event("hidden.bs.modal"));

    options.select("dragged");
    close();
    expect(document.activeElement).toBe(action);

    action.blur();
    list.matches = false;
    options.select("dragged");
    close();
    expect(document.activeElement).not.toBe(action);
  });

  it("gives no focus later for a form that did not open", () => {
    const { select, options, page } = selectable();
    select.mockImplementationOnce(() => {});

    options.select("dragged");
    document
      .getElementById("dialog")
      .dispatchEvent(new Event("hidden.bs.modal"));

    expect(document.activeElement).not.toBe(
      page.phoneHeadTarget.querySelector("button"),
    );
  });

  it("gives the focus back without scrolling the page", () => {
    const { options, page } = selectable();
    const focus = vi.fn();
    page.phoneHeadTarget.querySelector("button").focus = focus;

    options.select("dragged");
    document
      .getElementById("dialog")
      .dispatchEvent(new Event("hidden.bs.modal"));

    expect(focus).toHaveBeenCalledWith({ preventScroll: true });
  });

  it.each([
    ["is cancelled by the system", { type: "touchcancel" }],
    ["still has a finger down", { type: "touchend", touches: [{}] }],
  ])("is none when the drag %s", (_, jsEvent) => {
    const { select, options, calendar } = selectable();

    options.select({ jsEvent });

    expect(select).not.toHaveBeenCalled();
    expect(calendar.asked).toContain("unselect");
  });

  // FullCalendar reports a tap from a timer, which may run before the browser
  // sends the click of that tap.
  describe("and the click of its tap", () => {
    const click = (detail = 1) => {
      const event = new MouseEvent("click", {
        bubbles: true,
        cancelable: true,
        detail,
      });
      const heard = vi.fn();
      const dialog = document.getElementById("dialog");
      dialog.addEventListener("click", heard);
      dialog.dispatchEvent(event);
      dialog.removeEventListener("click", heard);
      return {
        pressed: heard.mock.calls.length,
        stopped: event.defaultPrevented,
      };
    };

    function tapped() {
      const made = selectable();
      document.body.append(made.page.element);
      press(made.page);
      return made;
    }

    it("presses nothing in the form when it comes after the form opened", () => {
      const { options, page } = tapped();

      options.dateClick(tap(lifted(page.calendarTarget)));

      expect(click()).toEqual({ pressed: 0, stopped: true });
      expect(click()).toEqual({ pressed: 1, stopped: false });
    });

    it("is not waited for when it has already come", () => {
      const { options, page } = tapped();
      page.calendarTarget.click();

      options.dateClick(tap(lifted(page.calendarTarget)));

      expect(click()).toEqual({ pressed: 1, stopped: false });
    });

    it("is not waited for once a finger is down again, or for a key", () => {
      const { options, page } = tapped();
      options.dateClick(tap(lifted(page.calendarTarget)));
      document
        .getElementById("dialog")
        .dispatchEvent(new MouseEvent("pointerdown", { bubbles: true }));
      expect(click()).toEqual({ pressed: 1, stopped: false });

      press(page);
      options.dateClick(tap(lifted(page.calendarTarget)));
      expect(click(0)).toEqual({ pressed: 1, stopped: false });
    });
  });

  it.each([
    ["2027-03-16", "2027-03-16T09:00:00", "2027-03-16T10:00:00"],
    ["2026-12-23", "2026-12-23T13:00:00", "2026-12-23T14:00:00"],
  ])("by the head's button is on the day shown (%s)", (day, from, to) => {
    const { select, phone, calendar } = selectable();
    calendar.gotoDate(day);

    phone.add();

    expect(select).toHaveBeenCalledExactlyOnceWith({
      startStr: from,
      endStr: to,
      allDay: false,
      view: expect.objectContaining({ type: "timeGridDay" }),
    });
  });

  it("by the head's button stays on the day shown after 11 at night", () => {
    const { select, phone, calendar } = selectable();
    vi.setSystemTime(new Date("2026-12-24T04:10:00Z"));
    calendar.gotoDate("2026-12-23");

    phone.add();

    expect(select.mock.lastCall[0]).toMatchObject({
      startStr: "2026-12-23T23:00:00",
      endStr: "2026-12-24T00:00:00",
    });
  });

  it("counts a lift that says nothing of its finger as one that stayed", () => {
    const { select, options, page } = selectable();
    press(page);
    options.dateClick(tap({ type: "touchend", target: page.calendarTarget }));

    expect(select).toHaveBeenCalledTimes(1);
  });

  it("is not listened for on a calendar nothing is chosen on", () => {
    const { phone } = started(true);
    const options = phone.options({});

    expect(options.select).toBeUndefined();
    expect(options.dateClick).toBeUndefined();
  });
});

describe("the list", () => {
  const event = (title) => ({ title, extendedProps: {} });

  function row(day = "2027-03-16") {
    const table = document.createElement("table");
    const body = document.createElement("tbody");
    const heading = document.createElement("tr");
    heading.className = "fc-list-day";
    heading.dataset.date = day;
    const el = document.createElement("tr");
    const dot = document.createElement("td");
    dot.innerHTML = '<span class="fc-list-event-dot"></span>';
    const title = document.createElement("td");
    el.append(dot, title);
    body.append(heading, el);
    table.append(body);
    document.body.append(table);
    return el;
  }

  it("writes a row from what the page says of an event", () => {
    const { phone } = started(true, {
      listEntry: () => ({ title: "Away", detail: "Class", opens: true }),
    });
    const view = phone.options({}).views.listWeek;
    const [cell] = view.eventContent({ event: event("x") }).domNodes;
    const [words] = cell.children;

    expect(cell.className).toBe("phone-row");
    expect(words.tagName).toBe("BUTTON");
    expect(words.type).toBe("button");
    expect([...words.children].map((line) => line.textContent)).toEqual([
      "Away",
      "Class",
    ]);
  });

  it("offers no press on a row that opens nothing", () => {
    const { phone } = started(true);
    const view = phone.options({}).views.listWeek;
    const [cell] = view.eventContent({ event: event("Shift") }).domNodes;

    expect(cell.firstElementChild.tagName).toBe("SPAN");
    expect(cell.textContent).toBe("Shift");
  });

  it("colours the edge, marks drafts and counts each row's own day while it is drawn", async () => {
    let count = "1 away";
    const days = [];
    const markDrawn = vi.fn();
    const eventsSet = vi.fn();
    const { phone } = started(true, {
      markDrawn,
      listEntry: (_, day) => {
        days.push(day);
        return { title: "Shift", away: count };
      },
    });
    const options = phone.options({ eventsSet });
    const view = options.views.listWeek;
    const el = row();
    const drawn = { extendedProps: { background: "#ff0000 0" } };
    el.lastElementChild.append(...view.eventContent({ event: drawn }).domNodes);
    const info = { el, event: drawn };
    const said = () =>
      [...el.querySelectorAll(".phone-row-away")].map((e) => e.textContent);
    const again = async () => {
      options.eventsSet([]);
      await Promise.resolve();
    };

    view.eventDidMount(info);
    expect(said()).toEqual(["1 away"]);
    expect(days.at(-1)).toBe("2027-03-16");
    count = "3 away";
    await again();

    expect(said()).toEqual(["3 away"]);
    expect(eventsSet).toHaveBeenCalledWith([]);
    expect(markDrawn).toHaveBeenCalledWith(info);
    expect(el.tabIndex).toBe(-1);
    expect(el.querySelector(".fc-list-event-dot").style.borderColor).toBe(
      "#ff0000",
    );

    // nobody away leaves no element
    count = "";
    await again();
    expect(said()).toEqual([]);

    view.eventWillUnmount(info);
    count = "4 away";
    await again();
    expect(said()).toEqual([]);
  });

  it("leaves a row with no colour or words of its own as it is drawn", () => {
    const { phone } = started(true);
    const el = document.createElement("div");

    phone
      .options({})
      .views.listWeek.eventDidMount({ el, event: { extendedProps: {} } });

    expect(el.tabIndex).toBe(-1);
    expect(el.innerHTML).toBe("");
  });
});

describe("a new day", () => {
  const nextDay = () => vi.setSystemTime(new Date("2026-12-24T17:15:00Z"));
  const look = () => document.dispatchEvent(new Event("visibilitychange"));

  it.each([
    ["is looked at again", look],
    ["is restored", () => window.dispatchEvent(new Event("pageshow"))],
  ])("is shown when a page left open %s", (_, happens) => {
    const { calendar, phone } = started(true);
    calendar.gotoDate("2026-12-23");
    phone.show(calendar);

    nextDay();
    happens();

    expect(head()).toMatchObject({
      calendarPhoneHeadTodayValue: "2026-12-24",
      calendarPhoneHeadDayValue: "2026-12-24",
    });
    phone.stop();
  });

  it("comes by itself at midnight in Toronto", () => {
    const { calendar, phone } = started(true);
    calendar.gotoDate("2026-12-23");
    phone.show(calendar);

    // 12:15 to midnight
    vi.advanceTimersByTime(11.75 * 3600000 + 1000);

    expect(head().calendarPhoneHeadTodayValue).toBe("2026-12-24");
    phone.stop();
  });

  // the clocks change in the night: that day is 23 or 25 hours long
  it.each([
    ["spring", "2027-03-14T05:00:00Z", 23, "2027-03-15"],
    ["autumn", "2027-11-07T04:00:00Z", 25, "2027-11-08"],
  ])("comes at midnight after the %s night", (_, midnight, hours, next) => {
    vi.setSystemTime(new Date(midnight));
    const { calendar, phone } = started(true);
    phone.show(calendar);
    const day = head().calendarPhoneHeadTodayValue;

    vi.advanceTimersByTime(hours * 3600000 - 1000);
    expect(head().calendarPhoneHeadTodayValue).toBe(day);
    vi.advanceTimersByTime(2000);

    expect(head().calendarPhoneHeadTodayValue).toBe(next);
    phone.stop();
  });

  it("tells the page when it moves to the new day by itself, and only then", () => {
    for (const [search, times] of [
      ["/calendar", 1],
      ["/calendar?date=2027-03-16", 0],
    ]) {
      open(search);
      vi.setSystemTime(new Date("2026-12-23T17:15:00Z"));
      const dayTurned = vi.fn();
      const { calendar, phone } = started(true, { dayTurned });
      phone.show(calendar);

      nextDay();
      look();
      look();

      expect(dayTurned).toHaveBeenCalledTimes(times);
      phone.stop();
    }
  });

  it("leaves the day an address names, and a wider window's, where they are", () => {
    for (const [narrow, search] of [
      [true, "/calendar?date=2027-03-16"],
      [false, "/calendar"],
    ]) {
      open(search);
      vi.setSystemTime(new Date("2026-12-23T17:15:00Z"));
      const { calendar, phone } = started(narrow);
      phone.show(calendar);

      nextDay();
      look();

      expect(head()).toMatchObject({
        calendarPhoneHeadTodayValue: "2026-12-24",
        calendarPhoneHeadDayValue: "2027-03-16",
      });
      phone.stop();
    }
  });

  it("is not looked for once the page is left", () => {
    const { calendar, phone, page } = started(true);
    phone.show(calendar);
    phone.stop();

    nextDay();
    look();
    vi.advanceTimersByTime(24 * 3600000);

    expect(head().calendarPhoneHeadTodayValue).toBe("2026-12-23");
    expect(page.element.classList.contains("calendar-phone")).toBe(false);
  });
});

it("names the calendar after the month, on a phone only", () => {
  const { list, page, phone } = started(true);
  const month = page.phoneHeadTarget.querySelector("h2");

  expect(page.calendarTarget.getAttribute("role")).toBe("region");
  expect(page.calendarTarget.getAttribute("aria-labelledby")).toBe(month.id);
  expect(month.id).not.toBe("");

  list.cross(false);
  expect(page.calendarTarget.hasAttribute("role")).toBe(false);
  expect(page.calendarTarget.hasAttribute("aria-labelledby")).toBe(false);
  phone.stop();
});

it("gives a wider window the side by side or overlap it had, where the page said nothing", () => {
  const { list, calendar, phone } = started(
    false,
    {},
    {
      slotEventOverlap: undefined,
      weekends: undefined,
    },
  );

  list.cross(true);
  list.cross(false);

  expect(calendar.options.slotEventOverlap).toBe(true);
  expect(calendar.options.weekends).toBe(true);
  phone.stop();
});

it("lays the page out again after a print during which the device was turned", async () => {
  const { list, calendar, phone } = started(false);

  window.dispatchEvent(new Event("beforeprint"));
  list.cross(true);
  window.dispatchEvent(new Event("afterprint"));
  await new Promise((resolve) => requestAnimationFrame(resolve));

  expect(calendar.asked).toContain("timeGridDay");
  phone.stop();
});

describe("the day picked, in the list", () => {
  const headings = (page, ...days) => {
    page.calendarTarget.querySelector("tbody").innerHTML = days
      .map((day) => `<tr class="fc-list-day" data-date="${day}"></tr>`)
      .join("");
    return [...page.calendarTarget.querySelectorAll(".fc-list-day")].map(
      (row) => (row.scrollIntoView = vi.fn()),
    );
  };

  it("comes to the top: the next heading for a day with nothing", () => {
    const { page, phone } = started(true);
    const [before, after] = headings(page, "2027-03-15", "2027-03-18");

    phone.choose({ date: "2027-03-17" });

    expect(before).not.toHaveBeenCalled();
    expect(after).toHaveBeenCalledWith({ block: "start" });
  });

  it("comes to the top when the list is chosen", () => {
    const { page, phone } = started(true);
    const [row] = headings(page, "2027-03-16");

    phone.choose({ view: "listWeek" });

    expect(row).toHaveBeenCalledWith({ block: "start" });
  });

  it("gives up a day still sought when a week is stepped", async () => {
    const { page, phone } = started(true);
    const options = phone.options({});
    options.loading(true);
    phone.choose({ today: true });

    phone.choose({ weeks: 1 });
    const [row] = headings(page, "2026-12-30");
    options.loading(false);
    await new Promise((resolve) => requestAnimationFrame(resolve));

    expect(row).not.toHaveBeenCalled();
    phone.stop();
  });

  it("comes to the top once the feeds have answered", async () => {
    const { page, phone } = started(true);
    const loading = vi.fn();
    const options = phone.options({ loading });
    options.loading(true);

    phone.choose({ today: true });
    const [row] = headings(page, "2026-12-23");
    options.loading(false);
    await new Promise((resolve) => requestAnimationFrame(resolve));

    expect(loading.mock.calls).toEqual([[true], [false]]);
    expect(row).toHaveBeenCalledWith({ block: "start" });
  });
});

it("goes to the address's day, or to today, when the window narrows", () => {
  for (const [search, day] of [
    ["/calendar?date=2027-03-16", "2027-03-16"],
    ["/calendar", "2026-12-23"],
  ]) {
    open(search);
    const { list, calendar, phone } = started(false);
    calendar.gotoDate("2027-03-14");

    list.cross(true);

    expect(calendar.date.toISOString().slice(0, 10)).toBe(day);
    phone.stop();
  }
});

it("tells the head when the dates change, after the page's own work", () => {
  const datesSet = vi.fn();
  const { phone, calendar } = started(true);
  const options = phone.options({ datesSet });

  options.datesSet({ view: calendar.view });

  expect(datesSet).toHaveBeenCalledTimes(1);
  expect(head().calendarPhoneHeadDayValue).toBe("2027-03-16");
});
