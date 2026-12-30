// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { CALENDAR_TEXTS } from "./calendar_texts_fixture.js";

vi.mock("@fullcalendar/core", () => ({
  createPlugin: (plugin) => plugin,
  sliceEvents: (props) => props.slices,
}));

const tooltips = new Map();
const hidden = [];
vi.mock("bootstrap", () => ({
  Tooltip: class {
    static getInstance(el) {
      return tooltips.has(el)
        ? { dispose: () => tooltips.delete(el), hide: () => hidden.push(el) }
        : undefined;
    }
  },
}));

const eventClick = vi.fn();
vi.mock("../../../app/javascript/src/calendar_helper.js", () => ({
  eventClick,
}));

vi.mock("@fullcalendar/core/internal", () => ({
  EventImpl: class {
    constructor(context, def, instance) {
      Object.assign(this, { context, def, instance });
    }
  },
}));

const { staffView } = await import("../../../app/javascript/src/staff_view.js");

const wall = (text) => new Date(`${text}Z`);
let count = 0;
// What sliceEvents gives for one row of a feed.
function slice(start, end, extendedProps, more = {}) {
  const instanceId = `i${(count += 1)}`;
  return {
    def: {
      defId: `d${instanceId}`,
      publicId: more.id ?? `event-${count}`,
      title: more.title ?? "Shift",
      allDay: Boolean(more.allDay),
      hasEnd: more.hasEnd ?? true,
      extendedProps,
    },
    ui: { backgroundColor: "" },
    instance: {
      instanceId,
      defId: `d${instanceId}`,
      range: { start: wall(start), end: wall(end) },
    },
  };
}
const monday = (from, to) => [`2027-03-15T${from}`, `2027-03-15T${to}`];
const eventOf = (from, to, ids, more = {}) =>
  slice(
    ...monday(from, to),
    {
      eventType: "shift",
      titleAlone: more.title ?? "Shift",
      draft: more.draft,
      description: more.description,
      background: "linear-gradient(to right, #ff0000 0%, #ff0000 100%)",
      assignedUsers: ids.map((id) => ({
        id,
        name: id === 0 ? "Unassigned" : `Person ${id} Last`,
      })),
    },
    more,
  );
const awayOf = (from, to, userId, extra = {}, more = {}) =>
  slice(
    ...monday(from, to),
    {
      userId,
      staffName: `Person ${userId}`,
      eventType: "unavailability",
      title: "Lecture",
      ...extra,
    },
    more,
  );

const boxes = (ids, checked = true) =>
  ids.map((id) => ({ value: String(id), checked }));

function sign(id, hidden) {
  const el = document.createElement("span");
  el.dataset.id = String(id);
  el.hidden = hidden;
  el.setAttribute("aria-label", "A linked calendar cannot be read.");
  return el;
}

// a row of a feed, as far as the days of the view and its signs go
const rowOf = (start, end, extendedProps = {}) => ({
  start: `${start}:00-04:00`,
  end: end && `${end}:00-04:00`,
  extendedProps,
});

// what a feed holds: its rows, and the range it was asked for
const ASKED = {
  startStr: "2027-03-14T00:00:00-05:00",
  endStr: "2027-03-21T00:00:00-04:00",
};
const held = (rows = [], range = ASKED) => ({ rows, range });
const feeds = (more = {}) => ({
  events: held(),
  unavailabilities: held(),
  elsewhere: held(),
  ...more,
});

function pageOf({ lang = "en", weekends = true, ...more } = {}) {
  const format = (value, options) =>
    new Intl.DateTimeFormat(lang, {
      ...options,
      meridiem: undefined,
      omitCommas: undefined,
      timeZone: "UTC",
    }).format(wall(value));
  return {
    language: lang,
    loading: false,
    failedFeeds: new Map(),
    texts: CALENDAR_TEXTS[lang],
    staffValue: [
      { id: 1, name: "Ann", color: "#ff0000" },
      { id: 2, name: "Bob", color: null },
    ],
    staffTargets: boxes([1, 2]),
    staffEventsTargets: boxes([1, 2]),
    unreadableStaffTargets: [sign(1, true), sign(2, true)],
    eventTypeTargets: boxes(["shift", "other"]),
    rowsByFeed: feeds({
      events: held([rowOf("2027-03-20T10:00", "2027-03-20T11:00")]),
    }),
    staffHours: vi.fn(() => (id) => `${id} hrs`),
    calendarTarget: document.createElement("div"),
    calendar: {
      getOption: (name) =>
        ({ weekends, slotMinTime: "07:00:00", slotMaxTime: "22:00:00" })[name],
      formatDate: format,
      formatRange: (start, end) =>
        `${start.slice(11, 16)} – ${end.slice(11, 16)}`,
      getCurrentData: () => "data",
      setOption: vi.fn(),
    },
    addTooltip: vi.fn(({ el }) => tooltips.set(el, true)),
    ...more,
  };
}

const WEEK = { start: wall("2027-03-14T00:00"), end: wall("2027-03-21T00:00") };
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

let views;
let root;
// The shifts in other spaces, which sliceEvents leaves out: read from the store.
function storeOf(shifts) {
  return {
    defs: Object.fromEntries(shifts.map(({ def }) => [def.defId, def])),
    instances: Object.fromEntries(
      shifts.map(({ instance }) => [instance.instanceId, instance]),
    ),
  };
}
const thereOf = (from, to, userId, extra = {}) =>
  slice(...monday(from, to), {
    elsewhere: { userId, space: "Brunsfield", draft: false, ...extra },
  });

async function draw(page, slices = [], range = WEEK, shifts = []) {
  views ??= staffView(page);
  const eventStore = storeOf([...slices, ...shifts]);
  const props = { slices, eventStore, dateProfile: { activeRange: range } };
  [root] = views.plugin.views.staffWeek.content(props).domNodes;
  // moving the node would take the keyboard off it
  if (!root.isConnected) document.body.append(root);
  await settle();
  return root;
}

const rowNames = () =>
  [...root.querySelectorAll("tbody .staff-name")].map((el) => el.textContent);
const cell = (row, day) =>
  root.querySelectorAll("tbody tr")[row].querySelectorAll("td")[day];
const blocks = (row, day = 1) => [
  ...cell(row, day).querySelectorAll(".staff-block"),
];
const labels = (row, day = 1) =>
  blocks(row, day).map((el) => el.getAttribute("aria-label"));
const free = () =>
  [...root.querySelectorAll("tbody tr")].map((tr) => {
    const text = tr.querySelector("[data-free]");
    return text && !text.hidden ? text.textContent : null;
  });

beforeEach(() => {
  views = undefined;
  tooltips.clear();
  eventClick.mockClear();
});

afterEach(() => {
  views?.plugin.views.staffWeek.willUnmount();
  document.body.innerHTML = "";
});

describe("the staff view", () => {
  it("is a view of one week and a view of one day", () => {
    const { plugin } = staffView(pageOf());

    expect(plugin.views.staffWeek.duration).toEqual({ weeks: 1 });
    expect(plugin.views.staffDay.duration).toEqual({ days: 1 });
  });

  it("hides the toolbar's chevrons from screen readers, as the other views do", () => {
    const page = pageOf();
    page.calendarTarget.innerHTML = `<span class="fc-icon" role="img"></span>`;

    staffView(page).plugin.views.staffWeek.didMount();

    const chevron = page.calendarTarget.firstElementChild;
    expect(chevron.getAttribute("aria-hidden")).toBe("true");
  });

  // FullCalendar 6.1.20 draws a custom view anew at every option that is set,
  // so a view that set one as it was mounted or dropped would never come to rest.
  it("sets no option of the calendar as it is mounted, drawn or dropped", async () => {
    const page = pageOf();
    const view = staffView(page).plugin.views.staffWeek;

    view.content({
      slices: [],
      eventStore: storeOf([]),
      dateProfile: { activeRange: WEEK },
    });
    view.didMount();
    view.willUnmount();
    await settle();

    expect(page.calendar.setOption).not.toHaveBeenCalled();
  });

  it("draws a table with a column for each day and a row for each person", async () => {
    await draw(pageOf());

    expect(root.querySelectorAll('thead th[scope="col"]')).toHaveLength(8);
    expect(root.querySelectorAll('tbody th[scope="row"]')).toHaveLength(2);
    expect(rowNames()).toEqual(["Ann", "Bob"]);
    expect(root.querySelector("thead th").textContent).toBe("Staff member");
    expect(root.querySelector(".staff-total").textContent).toBe("1 hrs");
    expect(root.querySelector(".staff-swatch").style.backgroundColor).toBe(
      "#ff0000",
    );
  });

  it("leaves the weekend out when it is hidden, and marks today", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date("2027-03-16T16:00:00Z"));
    await draw(pageOf({ weekends: false }));

    const heads = [...root.querySelectorAll("thead .staff-day")];
    expect(heads).toHaveLength(5);
    expect(heads.map((th) => th.getAttribute("aria-current"))).toEqual([
      null,
      "date",
      null,
      null,
      null,
    ]);
  });

  it.each([
    ["en", ["8", "10", "12", "2", "4"]],
    ["fr", ["8", "10", "12", "14", "16"]],
  ])("writes every second hour under each day (%s)", async (lang, expected) => {
    await draw(pageOf({ lang }));

    const hours = root.querySelector("thead .staff-hours");
    expect([...hours.children].map((el) => el.textContent)).toEqual(expected);
    expect(root.querySelector("table").style.getPropertyValue("--step")).toBe(
      "0.2",
    );
  });

  it("has the rows ticked under either filter", async () => {
    await draw(
      pageOf({
        staffTargets: boxes([1, 2], false),
        staffEventsTargets: boxes([2]),
      }),
    );

    expect(rowNames()).toEqual(["Bob"]);
  });

  it("writes an event's title, and says its time and whole names", async () => {
    await draw(pageOf(), [eventOf("09:00", "11:00", [1, 2])]);

    const [block] = blocks(0);
    expect(block.getAttribute("aria-label")).toBe(
      "Shift · 09:00 – 11:00 · Person 1 Last, Person 2 Last",
    );
    expect(block.querySelector(".staff-title").textContent).toBe("Shift");
    expect(block.textContent).toBe("Shift+1");
    expect(block.dataset.muted).toBe("event");
    expect(block.style.borderColor).toBe("#ff0000");
    expect(labels(1)).toHaveLength(1);
    expect(block.style.getPropertyValue("--from")).toBe("0.1");
    expect(block.style.getPropertyValue("--to")).toBe("0.3");
  });

  it("marks a draft for the drafts menus and says it is one", async () => {
    await draw(pageOf(), [eventOf("09:00", "11:00", [1], { draft: true })]);

    const [block] = blocks(0);
    expect(block.dataset.eventId).toMatch(/^event-/);
    expect(block.dataset.muted).toBe("draft");
    expect(block.getAttribute("aria-label")).toContain(" · draft");
  });

  it("warns of an event while the person is away", async () => {
    await draw(pageOf(), [
      awayOf("09:00", "12:00", 1),
      eventOf("11:00", "13:00", [1]),
    ]);

    const [absence, event] = blocks(0);
    expect(event.querySelector(".staff-clash")).not.toBeNull();
    expect(event.getAttribute("aria-label")).toContain(" · away then");
    expect(absence.querySelector(".staff-clash")).toBeNull();
  });

  it("writes an absence without words on it, saying when and why", async () => {
    await draw(pageOf(), [
      awayOf("09:00", "12:00", 1, { description: "Room 2" }),
    ]);

    const [block] = blocks(0);
    expect(block.textContent).toBe("");
    expect(block.dataset.away).toBe("");
    expect(block.getAttribute("aria-label")).toMatch(
      /^Away · .*9:00.* – .*12:00.* · Lecture · Room 2 · Ann$/,
    );
  });

  // As FullCalendar builds it from what is drawn, so that it opens also while
  // the calendar holds newer events than the rows (another feed loading).
  it("opens what the week view opens: the event drawn", async () => {
    const absence = awayOf("09:00", "12:00", 1);
    await draw(pageOf({ loading: true }), [absence]);

    blocks(0)[0].click();

    expect(eventClick.mock.calls).toMatchObject([
      [{ context: "data", def: absence.def, instance: absence.instance }],
    ]);
  });

  it("hides a block's tooltip as it opens, which a finger does not leave", async () => {
    await draw(pageOf(), [eventOf("09:00", "10:00", [1])]);
    const [block] = blocks(0);

    block.click();
    await settle();

    expect(hidden).toContain(block);
    expect(eventClick).toHaveBeenCalledOnce();
  });

  it("says that an absence of a linked calendar opens nothing", async () => {
    await draw(pageOf(), [
      awayOf("09:00", "12:00", 1, { eventType: undefined }),
      awayOf("13:00", "14:00", 1),
    ]);

    expect(blocks(0).map((el) => el.getAttribute("aria-disabled"))).toEqual([
      "true",
      null,
    ]);
  });

  it("leaves out what is neither an event nor an absence", async () => {
    await draw(pageOf(), [
      slice(...monday("09:00", "10:00"), { name: "Imported" }),
      slice(...monday("09:00", "10:00"), { away: {} }),
    ]);

    expect(root.querySelectorAll(".staff-block")).toHaveLength(0);
  });

  it("gives an all-day event no time", async () => {
    const all = slice(
      "2027-03-15T00:00",
      "2027-03-16T00:00",
      { eventType: "shift", assignedUsers: [{ id: 1, name: "Ann" }] },
      { allDay: true },
    );
    await draw(pageOf(), [all]);

    expect(labels(0)).toEqual(["Shift · Ann"]);
    expect(blocks(0)[0].style.getPropertyValue("--to")).toBe("1");
  });

  it("names the rows of events that belong to nobody listed", async () => {
    await draw(pageOf(), [
      eventOf("09:00", "10:00", [0]),
      eventOf("09:00", "10:00", [9]),
    ]);

    expect(rowNames()).toEqual([
      "Nobody assigned",
      "Ann",
      "Bob",
      "Not on the staff list",
    ]);
    expect(labels(0)[0]).toContain("Unassigned");
    expect(root.querySelectorAll(".staff-total")).toHaveLength(2);
  });

  it("says who is free all week, and nothing more for an empty cell", async () => {
    await draw(pageOf(), [eventOf("09:00", "10:00", [1])]);

    expect(free()).toEqual([null, "free all week"]);
    expect(cell(1, 3).textContent).toBe("");
  });

  it("says free all day for a single day", async () => {
    const day = {
      start: wall("2027-03-15T00:00"),
      end: wall("2027-03-16T00:00"),
    };
    await draw(pageOf(), [], day);

    expect(free()).toEqual(["free all day", "free all day"]);
  });

  it.each(["events", "unavailabilities"])(
    "does not say free while the %s are missing",
    async (feed) => {
      const page = pageOf();
      page.failedFeeds.set(feed, ["could not be loaded"]);
      await draw(page);

      expect(free()).toEqual([null, null]);
    },
  );

  it("does not say free while a feed loads, and says it when told that one answered", async () => {
    const page = pageOf({ loading: true });
    page.failedFeeds.set("imported", ["could not be loaded"]);
    await draw(page);
    expect(free()).toEqual([null, null]);

    page.loading = false;
    views.settled();

    expect(free()).toEqual(["free all week", "free all week"]);
  });

  it("warns beside a person whose linked calendar cannot be read, and does not call them free", async () => {
    await draw(pageOf({ unreadableStaffTargets: [sign(2, false)] }));

    const [ann, bob] = root.querySelectorAll("tbody th");
    expect(ann.textContent).not.toContain("cannot be read");
    expect(bob.querySelector(".visually-hidden").textContent).toBe(
      "A linked calendar cannot be read.",
    );
    expect(free()).toEqual(["free all week", null]);
  });

  it("shows the colour only under 28 px, and the others' number from 48 px", async () => {
    const widths = { Narrow: 27, Small: 28, Wide: 48 };
    vi.spyOn(HTMLElement.prototype, "offsetWidth", "get").mockImplementation(
      function () {
        const title = this.querySelector(".staff-title");
        return widths[title?.textContent] ?? 0;
      },
    );
    await draw(pageOf(), [
      eventOf("09:00", "10:00", [1], { title: "Narrow" }),
      eventOf("10:00", "11:00", [1], { title: "Small" }),
      eventOf("11:00", "12:00", [1], { title: "Wide" }),
    ]);

    expect(
      blocks(0).map((el) => [
        el.hasAttribute("data-bare"),
        el.hasAttribute("data-wide"),
      ]),
    ).toEqual([
      [true, false],
      [false, false],
      [false, true],
    ]);
  });

  it("gives a shared event each row's colour, and counts the others", async () => {
    const page = pageOf();
    page.staffValue[1].color = "#0000ff";
    await draw(page, [eventOf("09:00", "10:00", [1, 2])]);

    const [ann] = blocks(0);
    const [bob] = blocks(1);
    expect(ann.style.borderColor).toBe("#ff0000");
    expect(bob.style.borderColor).toBe("#0000ff");
    expect(ann.querySelector(".staff-more").textContent).toBe("+1");
    expect(ann.style.getPropertyValue("--title-lines")).toBe("2");
  });

  it("keeps grey a block of somebody without a colour, and of no row", async () => {
    await draw(pageOf(), [
      eventOf("09:00", "10:00", [2]),
      eventOf("11:00", "12:00", [0]),
    ]);

    const [nobody] = blocks(0);
    const [bob] = blocks(2);
    [nobody, bob].forEach((block) => {
      expect(block.dataset.muted).toBe("event");
      expect(block.style.borderColor).toBe("");
      expect(block.querySelector(".staff-more")).toBeNull();
      expect(block.style.getPropertyValue("--title-lines")).toBe("3");
    });
  });

  it("gives one line to each of two events at once", async () => {
    await draw(pageOf(), [
      eventOf("09:00", "11:00", [1]),
      eventOf("10:00", "12:00", [1]),
    ]);

    expect(
      blocks(0).map((el) => el.style.getPropertyValue("--title-lines")),
    ).toEqual(["1", "1"]);
  });

  it("says above the table what the drawing means", async () => {
    await draw(pageOf(), [eventOf("09:00", "10:00", [1])]);
    const legend = () =>
      [...root.querySelectorAll(".staff-legend > span")].map(
        (el) => el.textContent,
      );
    expect(root.firstElementChild.className).toBe("staff-legend");
    expect(legend()).toEqual(["Away", "Assigned", "Empty means free"]);

    await draw(pageOf(), [
      awayOf("09:00", "12:00", 1),
      eventOf("10:00", "11:00", [1]),
    ]);
    expect(legend()).toEqual([
      "Away",
      "Assigned",
      "Empty means free",
      "Away or in another space then",
    ]);
  });

  // from the start of one hour to the next: under 22 px their labels touch
  it.each([
    [21.9, true],
    [22, false],
  ])("leaves out every second hour label %s px apart: %s", async (px, few) => {
    vi.spyOn(HTMLElement.prototype, "offsetWidth", "get").mockImplementation(
      function () {
        if (!this.matches(".staff-hours")) return 0;
        const table = this.closest(".staff-table");
        return px / Number(table.style.getPropertyValue("--step"));
      },
    );

    await draw(pageOf());

    expect(root.hasAttribute("data-few-hours")).toBe(few);
  });

  // the table's own width: what sticks out of it does not count
  it("scrolls in its own box only when its table is wider than it", async () => {
    let wide = 900;
    vi.spyOn(HTMLElement.prototype, "offsetWidth", "get").mockImplementation(
      function () {
        return this.matches(".staff-table") ? wide : 100;
      },
    );
    vi.spyOn(HTMLElement.prototype, "scrollWidth", "get").mockImplementation(
      () => 900,
    );
    vi.spyOn(HTMLElement.prototype, "clientWidth", "get").mockImplementation(
      () => 500,
    );
    await draw(pageOf());
    expect(root.hasAttribute("data-scrolls")).toBe(true);

    wide = 500;
    await draw(pageOf());
    expect(root.hasAttribute("data-scrolls")).toBe(false);
  });

  it("keeps the keyboard on its block when drawn again, and drops the old tooltips", async () => {
    const event = eventOf("09:00", "10:00", [1]);
    await draw(pageOf(), [event]);
    const first = blocks(0)[0];
    first.focus();

    await draw(pageOf(), [event]);

    expect(document.activeElement).toBe(blocks(0)[0]);
    expect(blocks(0)[0]).not.toBe(first);
    expect([...tooltips.keys()]).toEqual(blocks(0));
  });

  it("takes no focus when drawn again from elsewhere", async () => {
    await draw(pageOf(), [eventOf("09:00", "10:00", [1])]);
    await draw(pageOf(), [eventOf("09:00", "10:00", [1])]);

    expect(document.activeElement).toBe(document.body);
  });

  it("disposes its tooltips when the view is left", async () => {
    await draw(pageOf(), [eventOf("09:00", "10:00", [1])]);

    views.plugin.views.staffWeek.willUnmount();
    root.remove();
    await settle();

    expect(tooltips.size).toBe(0);
  });

  // An option that is set mounts the view anew before the old one is dropped.
  it("keeps its tooltips when another of it has taken its place", async () => {
    await draw(pageOf(), [eventOf("09:00", "10:00", [1])]);

    views.plugin.views.staffWeek.willUnmount();
    await settle();

    expect(tooltips.size).toBe(1);
  });
});

describe("free, in the staff view", () => {
  const NOTHING = [null, null];
  const BOTH = ["free all week", "free all week"];
  const freeKey = () => root.querySelector('[data-key-of="free"]').textContent;
  const notes = () =>
    [...root.querySelectorAll("tbody tr")].map((tr) =>
      [...tr.querySelectorAll(".staff-hidden")].map((el) => el.textContent),
    );
  const unticking = (ids, off) =>
    ids.map((id) => ({ value: String(id), checked: id !== off }));

  it.each([
    ["staffTargets", [["absences hidden"], []], "Empty means free"],
    ["staffEventsTargets", [["events hidden"], []], "Empty means free"],
  ])(
    "is not said of a person with a box unticked (%s)",
    async (filter, noted, key) => {
      await draw(pageOf({ [filter]: unticking([1, 2], 1) }));

      expect(free()).toEqual([null, "free all week"]);
      expect(notes()).toEqual(noted);
      expect(freeKey()).toBe(key);
    },
  );

  it("is said of nobody while an event type is hidden", async () => {
    await draw(pageOf({ eventTypeTargets: unticking([1, 2], 2) }));

    expect(free()).toEqual(NOTHING);
    expect(notes()).toEqual([["events hidden"], ["events hidden"]]);
    expect(freeKey()).toBe("Empty: nothing shown");
  });

  it("is what empty means once everything has answered", async () => {
    const page = pageOf({ loading: true });
    await draw(page);
    expect(freeKey()).toBe("Loading…");

    page.loading = false;
    views.settled();

    expect(freeKey()).toBe("Empty means free");
    expect(free()).toEqual(BOTH);
  });

  it.each(["events", "unavailabilities"])(
    "is not what empty means when the %s could not be loaded",
    async (feed) => {
      const page = pageOf();
      page.failedFeeds.set(feed, ["could not be loaded"]);
      await draw(page);

      expect(freeKey()).toBe("Some entries could not be loaded");
    },
  );

  // While a feed loads, FullCalendar draws the rows it had.
  it("shows nothing of the old rows while another week loads", async () => {
    const page = pageOf();
    const old = [eventOf("09:00", "10:00", [1])];
    await draw(page, old);
    page.loading = true;
    await draw(page, old);
    expect(root.hasAttribute("data-stale")).toBe(false);

    const next = {
      start: wall("2027-03-21T00:00"),
      end: wall("2027-03-28T00:00"),
    };
    await draw(page, old, next);
    expect(root.hasAttribute("data-stale")).toBe(true);

    page.loading = false;
    views.settled();
    expect(root.hasAttribute("data-stale")).toBe(false);
  });

  // While the week or month view is shown, the calendar holds other rows.
  it("shows nothing of the rows it left while the same week loads again", async () => {
    const page = pageOf();
    const old = [eventOf("09:00", "10:00", [1])];
    await draw(page, old);
    views.plugin.views.staffWeek.willUnmount();
    root.remove();
    await settle();
    views.settled();

    page.loading = true;
    await draw(page, old);

    expect(root.hasAttribute("data-stale")).toBe(true);
  });

  it.each([
    ["events", { assignedUsers: [{ id: 1 }] }],
    ["elsewhere", { elsewhere: { userId: 1 } }],
  ])(
    "is never said of somebody with a repeat among the %s that cannot be read",
    async (feed, props) => {
      // its one row is of a week that is not shown
      const row = rowOf("2027-01-04T10:00", "2027-01-04T11:00", {
        ...props,
        unreadableSeries: true,
      });
      await draw(pageOf({ rowsByFeed: feeds({ [feed]: held([row]) }) }));

      const [ann, bob] = root.querySelectorAll("tbody th");
      expect(ann.textContent).toContain(
        "A repeating entry cannot be read, so some may be missing.",
      );
      expect(bob.textContent).not.toContain("cannot be read");
      expect(free()).toEqual([null, "free all week"]);
    },
  );

  // Weekends shown again, the whole week is drawn before it is asked for.
  it.each(["events", "unavailabilities", "elsewhere"])(
    "shows nothing of a week the %s were not asked all of, while they load",
    async (feed) => {
      const weekdays = held([], {
        startStr: "2027-03-15T00:00:00-04:00",
        endStr: "2027-03-20T00:00:00-04:00",
      });
      const page = pageOf({ rowsByFeed: feeds({ [feed]: weekdays }) });
      await draw(page);

      page.loading = true;
      views.settled();

      expect(root.hasAttribute("data-stale")).toBe(true);
    },
  );

  it("shows nothing of a week drawn without a feed, while it is asked again", async () => {
    const page = pageOf();
    await draw(page);
    page.failedFeeds.set("unavailabilities", ["could not be loaded"]);
    views.settled();

    page.failedFeeds.clear();
    page.loading = true;
    views.settled();

    expect(root.hasAttribute("data-stale")).toBe(true);
  });

  it("is said of Monday to Friday only while weekends are hidden", async () => {
    await draw(pageOf({ weekends: false }));

    expect(free()).toEqual(["free Monday to Friday", "free Monday to Friday"]);
  });
});

describe("the words of the staff view's blocks", () => {
  const noEnd = { hasEnd: false };

  it("give no end to an entry that has none", async () => {
    await draw(pageOf(), [
      awayOf("09:00", "10:00", 1, {}, noEnd),
      slice(
        ...monday("13:00", "14:00"),
        { eventType: "shift", assignedUsers: [{ id: 1, name: "Ann" }] },
        noEnd,
      ),
    ]);

    const [absence, event] = labels(0);
    expect(absence).toMatch(/^Away · 9:00.AM · Lecture · Ann$/);
    expect(event).toMatch(/^Shift · 1:00.PM · Ann$/);
  });

  it.each([
    ["timed", "2027-03-15T09:00", "2027-03-17T17:00", /Mar 15, .* – Mar 17, /],
    [
      "over a night",
      "2027-03-15T21:00",
      "2027-03-16T09:00",
      /Mar 15, .* – Mar 16/,
    ],
    [
      "of whole days",
      "2027-03-15T00:00",
      "2027-03-18T00:00",
      /Mar 15 – Mar 17/,
    ],
  ])("say the days of an event over days, %s", async (_, start, end, days) => {
    const over = slice(start, end, {
      eventType: "shift",
      assignedUsers: [{ id: 1, name: "Ann" }],
    });
    await draw(pageOf(), [over]);

    expect(labels(0)[0]).toMatch(days);
  });

  it("say all day of a timed event of the whole day", async () => {
    const whole = slice("2027-03-15T00:00", "2027-03-16T00:00", {
      eventType: "shift",
      assignedUsers: [{ id: 1, name: "Ann" }],
    });
    await draw(pageOf(), [whole]);

    expect(labels(0)).toEqual(["Shift · All day · Ann"]);
  });

  it("keep why someone is away in the name, and give the tooltip it apart", async () => {
    const page = pageOf();
    await draw(page, [awayOf("09:00", "12:00", 1, { description: "Room 2" })]);

    const [[{ event }, text]] = page.addTooltip.mock.calls;
    expect(event.extendedProps).toEqual({ description: "Room 2" });
    expect(text).not.toContain("Room 2");
    expect(labels(0)[0]).toMatch(/ · Lecture · Room 2 · Ann$/);
  });

  it("count in +1 the other people, each once", async () => {
    await draw(pageOf(), [eventOf("09:00", "10:00", [1, 1, 2, 2, null])]);

    expect(blocks(0)[0].querySelector(".staff-more").textContent).toBe("+1");
  });
});

describe("what lies outside the hours, in the staff view", () => {
  const marks = (row) => [...cell(row, 1).querySelectorAll(".staff-out")];

  it("has a mark at the edge of the day that opens like a block", async () => {
    const late = awayOf("22:00", "23:30", 1);
    await draw(pageOf(), [late, eventOf("06:00", "08:00", [1])]);

    const [before, after] = marks(0);
    expect([before.dataset.edge, after.dataset.edge]).toEqual([
      "before",
      "after",
    ]);
    expect(after.dataset.away).toBe("");
    expect(after.getAttribute("aria-label")).toMatch(
      /^Away · .* · Lecture · Ann$/,
    );
    expect(tooltips.has(after)).toBe(true);
    after.click();
    expect(eventClick.mock.calls).toMatchObject([[{ def: late.def }]]);
  });

  it("counts a draft marked there as one on screen", async () => {
    await draw(pageOf(), [eventOf("22:00", "23:00", [1], { draft: true })]);

    const [mark] = marks(0);
    expect(mark.dataset.eventId).toMatch(/^event-/);
    expect(mark.getAttribute("aria-label")).toContain(" · draft");
  });

  it("keeps the edge of a marked day free in its header and every row", async () => {
    await draw(pageOf(), [eventOf("22:00", "23:00", [1])]);

    const marked = (edge) =>
      [...root.querySelectorAll(`[data-mark-${edge}]`)].map((el) => [
        el.parentElement.rowIndex,
        el.cellIndex,
      ]);
    const rows = root.querySelectorAll("tr").length;
    expect(marked("after")).toEqual(
      Array.from({ length: rows }, (_, row) => [row, 2]),
    );
    expect(marked("before")).toEqual([]);
  });

  it("says in a row how many share its height, the marks of one edge too", async () => {
    await draw(pageOf(), [
      eventOf("22:00", "23:00", [1]),
      eventOf("22:30", "23:30", [1]),
      eventOf("09:00", "10:00", [2]),
    ]);

    const track = (row) => cell(row, 1).querySelector(".staff-track");
    expect(track(0).dataset.shared).toBe("");
    expect(track(0).style.getPropertyValue("--most")).toBe("2");
    expect(track(1).dataset.shared).toBeUndefined();
  });

  it("drops the marks' tooltips with the blocks'", async () => {
    await draw(pageOf(), [eventOf("22:00", "23:00", [1])]);
    const [old] = marks(0);

    await draw(pageOf(), [eventOf("22:00", "23:00", [1])]);

    expect(tooltips.has(old)).toBe(false);
  });
});

describe("drawing the staff view", () => {
  // stated, since a phone lays the table out as blocks, which can drop them
  it("says what each part of the table is", async () => {
    await draw(pageOf());

    const roles = (selector) => [
      ...new Set(
        [...root.querySelectorAll(selector)].map((el) =>
          el.getAttribute("role"),
        ),
      ),
    ];
    expect(roles(".staff-table")).toEqual(["table"]);
    expect(roles("thead, tbody")).toEqual(["rowgroup"]);
    expect(roles("tr")).toEqual(["row"]);
    expect(roles("thead th")).toEqual(["columnheader"]);
    expect(roles("tbody th")).toEqual(["rowheader"]);
    expect(roles("td")).toEqual(["cell"]);
  });

  it("keeps the keyboard on the event when an earlier one is added", async () => {
    const later = eventOf("13:00", "14:00", [1], { id: "7" });
    await draw(pageOf(), [later]);
    blocks(0)[0].focus();

    await draw(pageOf(), [eventOf("09:00", "10:00", [1]), later]);

    expect(document.activeElement).toBe(blocks(0)[1]);
  });

  it("keeps the keyboard on an entry whose id is not a plain word", async () => {
    const theirs = awayOf("13:00", "14:00", 1, {}, { id: 'a"b]c' });
    await draw(pageOf(), [theirs]);
    blocks(0)[0].focus();

    await draw(pageOf(), [theirs]);

    expect(document.activeElement).toBe(blocks(0)[0]);
  });

  it("works out the hours once for all the rows", async () => {
    const page = pageOf();
    await draw(page);

    expect(page.staffHours).toHaveBeenCalledTimes(1);
  });

  it("reads every width before it writes on a block", async () => {
    const order = [];
    vi.spyOn(HTMLElement.prototype, "offsetWidth", "get").mockImplementation(
      function () {
        if (this.matches(".staff-block")) order.push("read");
        return 100;
      },
    );
    const toggle = Element.prototype.toggleAttribute;
    vi.spyOn(Element.prototype, "toggleAttribute").mockImplementation(
      function (name, force) {
        if (name === "data-bare") order.push("write");
        return toggle.call(this, name, force);
      },
    );
    await draw(pageOf(), [
      eventOf("09:00", "10:00", [1]),
      eventOf("10:00", "11:00", [1]),
    ]);

    expect(order).toEqual(["read", "read", "write", "write"]);
  });

  // a single hour left has no room for its label
  it("writes no hour that would stick out of the day", async () => {
    await draw(pageOf(), [eventOf("07:00", "22:00", [1])]);

    const hours = root.querySelector("thead .staff-hours").children;
    expect([...hours].map((el) => el.textContent).at(-1)).toBe("7");
  });

  it("colours a person's swatch by a property that takes only a colour", async () => {
    const page = pageOf();
    page.staffValue[0].color = "url(https://example.test/x)";
    await draw(page);

    const swatch = root.querySelector(".staff-swatch");
    expect(swatch.getAttribute("style") ?? "").not.toContain("example.test");
  });
});

describe("a shift in another space, in the staff view", () => {
  const drawing = (slices, shifts) => draw(pageOf(), slices, WEEK, shifts);
  const keys = () =>
    [...root.querySelectorAll(".staff-legend > span")].map(
      (el) => el.textContent,
    );

  it("is a block with the space's name, saying its times, which opens nothing", async () => {
    await drawing([], [thereOf("10:00", "14:00", 1)]);

    const [block] = blocks(0);
    expect(block.textContent).toBe("Brunsfield");
    expect(block.getAttribute("aria-label")).toBe(
      "Brunsfield · 10:00 – 14:00 · Ann",
    );
    expect(block.getAttribute("aria-disabled")).toBe("true");
    expect(block.dataset.elsewhere).toBe("");
    expect(block.dataset.muted).toBeUndefined();
    expect(block.style.borderColor).toBe("");
    expect(tooltips.has(block)).toBe(true);
    block.click();
    expect(eventClick).not.toHaveBeenCalled();
    expect(free()).toEqual([null, "free all week"]);
  });

  it("says that it is a draft, and is not one for the drafts menus", async () => {
    await drawing([], [thereOf("10:00", "14:00", 1, { draft: true })]);

    const [block] = blocks(0);
    expect(block.hasAttribute("data-draft")).toBe(true);
    expect(block.dataset.eventId).toBeUndefined();
    expect(block.getAttribute("aria-label")).toContain(" · draft");
  });

  it("warns on an event here at the same time", async () => {
    await drawing(
      [eventOf("13:00", "15:00", [1])],
      [thereOf("10:00", "14:00", 1)],
    );

    const [there, here] = blocks(0);
    expect(here.getAttribute("aria-label")).toContain(
      " · in another space then",
    );
    expect(here.querySelector(".staff-clash")).not.toBeNull();
    expect(there.querySelector(".staff-clash")).toBeNull();
    expect(keys()).toEqual([
      "Away",
      "Assigned",
      "In another space",
      "Empty means free",
      "Away or in another space then",
    ]);
  });

  it("is explained above the table only in a week that has one", async () => {
    await drawing([], []);
    expect(keys()).toEqual(["Away", "Assigned", "Empty means free"]);

    await drawing([], [thereOf("10:00", "14:00", 1)]);
    expect(keys()).toContain("In another space");
  });

  it("is waited for before anybody is free", async () => {
    const page = pageOf();
    page.failedFeeds.set("elsewhere", ["could not be loaded"]);
    await draw(page);

    expect(free()).toEqual([null, null]);
    expect(root.querySelector('[data-key-of="free"]').textContent).toBe(
      "Some entries could not be loaded",
    );
  });
});

describe("a warning, in the staff view", () => {
  const night = (start, end) =>
    slice(start, end, {
      eventType: "shift",
      assignedUsers: [{ id: 1, name: "Ann" }],
    });
  const absence = () =>
    slice("2027-03-20T00:00", "2027-03-20T09:00", {
      userId: 1,
      eventType: "unavailability",
    });
  const friday = () => night("2027-03-19T21:00", "2027-03-20T02:00");

  it("is on each day of an event that meets an absence after midnight", async () => {
    await draw(pageOf(), [friday(), absence()]);

    expect(blocks(0, 5)[0].querySelector(".staff-clash")).not.toBeNull();
  });

  // the calendar can hold what lies past the days it shows
  it("is given though the absence is on a day that is not shown", async () => {
    const weekdays = {
      start: wall("2027-03-15T00:00"),
      end: wall("2027-03-20T00:00"),
    };

    await draw(pageOf({ weekends: false }), [friday()], weekdays, [absence()]);

    expect(blocks(0, 4)[0].getAttribute("aria-label")).toContain("away then");
  });
});

describe("an empty weekend, in the staff view", () => {
  const LINE = "Saturday and Sunday are empty and not shown.";
  const days = () =>
    [...root.querySelectorAll("thead .staff-day")].map((th) => th.dataset.date);
  const line = () =>
    root.querySelector('[data-key-of="weekend"]:not([hidden])')?.textContent;
  const empty = (more = {}) => pageOf({ rowsByFeed: feeds(), ...more });

  it("is left out, and said to be", async () => {
    await draw(empty());

    expect(days()).toEqual([
      "2027-03-15",
      "2027-03-16",
      "2027-03-17",
      "2027-03-18",
      "2027-03-19",
    ]);
    expect(line()).toBe(LINE);
    expect(free()).toEqual(["free all week", "free all week"]);
  });

  it.each([
    ["events", "2027-03-20T10:00", "2027-03-20T11:00"],
    ["unavailabilities", "2027-03-14T10:00", "2027-03-14T11:00"],
    ["elsewhere", "2027-03-19T22:00", "2027-03-20T01:00"],
    ["unavailabilities", "2027-03-20T10:00", undefined],
  ])(
    "stays, both days, with a row of the %s on one (%s)",
    async (feed, start, end) => {
      const rowsByFeed = feeds({ [feed]: held([rowOf(start, end)]) });
      await draw(empty({ rowsByFeed }));

      expect(days()).toHaveLength(7);
      expect(line()).toBeUndefined();
    },
  );

  it("is left out though a row ends as Saturday starts, or is of another week", async () => {
    const rows = [
      rowOf("2027-03-19T22:00", "2027-03-20T00:00"),
      rowOf("2027-03-27T10:00", "2027-03-27T11:00"),
      { start: "2027-03-12", end: "2027-03-14", extendedProps: {} },
    ];
    await draw(empty({ rowsByFeed: feeds({ events: held(rows) }) }));

    expect(days()).toHaveLength(5);
  });

  it.each(["events", "elsewhere"])(
    "stays while a repeat among the %s cannot be read, of whatever week",
    async (feed) => {
      const row = rowOf("2027-01-02T10:00", "2027-01-02T11:00", {
        unreadableSeries: true,
      });
      await draw(empty({ rowsByFeed: feeds({ [feed]: held([row]) }) }));

      expect(days()).toHaveLength(7);
      expect(line()).toBeUndefined();
    },
  );

  it.each(["events", "unavailabilities", "elsewhere"])(
    "stays while the %s are missing",
    async (feed) => {
      const page = empty();
      page.failedFeeds.set(feed, ["could not be loaded"]);
      await draw(page);

      expect(days()).toHaveLength(7);
    },
  );

  it("stays when a linked calendar cannot be read", async () => {
    await draw(empty({ unreadableStaffTargets: [sign(2, false)] }));

    expect(days()).toHaveLength(7);
  });

  it("keeps the days as they were while a feed loads", async () => {
    const page = empty({ loading: true });
    await draw(page);
    expect(days()).toHaveLength(7);

    page.loading = false;
    await draw(page);
    expect(days()).toHaveLength(5);

    page.loading = true;
    page.rowsByFeed = feeds({
      events: held([rowOf("2027-03-20T10:00", "2027-03-20T11:00")]),
    });
    await draw(page);
    expect(days()).toHaveLength(5);
    // nothing is said of a weekend still on its way
    expect(line()).toBeUndefined();

    page.loading = false;
    await draw(page);
    expect(days()).toHaveLength(7);
  });

  it("is left out without a word when weekends are hidden", async () => {
    await draw(empty({ weekends: false }));

    expect(days()).toHaveLength(5);
    expect(line()).toBeUndefined();
  });

  it("is the day shown in the view of one day", async () => {
    const saturday = {
      start: wall("2027-03-20T00:00"),
      end: wall("2027-03-21T00:00"),
    };
    await draw(empty(), [], saturday);

    expect(days()).toEqual(["2027-03-20"]);
    expect(line()).toBeUndefined();
  });

  it("is not said after a feed has failed", async () => {
    const page = empty();
    await draw(page);
    expect(line()).toBe(LINE);

    page.failedFeeds.set("events", ["could not be loaded"]);
    views.settled();

    expect(line()).toBeUndefined();
  });

  // Weekends hidden, the calendar asks its feeds for Monday to Friday; showing
  // them draws the whole week before they are asked again.
  it.each(["events", "unavailabilities", "elsewhere"])(
    "is not judged by %s asked without it",
    async (feed) => {
      const range = {
        startStr: "2027-03-15T00:00:00-04:00",
        endStr: "2027-03-20T00:00:00-04:00",
      };
      await draw(empty({ rowsByFeed: feeds({ [feed]: held([], range) }) }));

      expect(days()).toHaveLength(7);
      expect(line()).toBeUndefined();
    },
  );

  const oneDay = (day, next) => ({
    start: wall(`2027-03-${day}T00:00`),
    end: wall(`2027-03-${next}T00:00`),
  });

  it("is not spoken of in the view of a weekday", async () => {
    await draw(empty(), [], oneDay(16, 17));

    expect(days()).toEqual(["2027-03-16"]);
    expect(line()).toBeUndefined();
  });

  it("leaves the one day shown in place while the next one loads", async () => {
    const page = empty();
    await draw(page);
    expect(days()).toHaveLength(5);

    page.loading = true;
    await draw(page, [], oneDay(20, 21));

    expect(days()).toEqual(["2027-03-20"]);
  });
});
