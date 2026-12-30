import { describe, expect, it } from "vitest";

import {
  axisOf,
  outsideOf,
  placeDay,
  staffRows,
} from "../../../app/javascript/src/staff_blocks.js";
import {
  DAY_MS,
  fieldValue,
  HOUR_MS,
  wallFromCalendar,
} from "../../../app/javascript/src/wall_time.js";

// Sunday 14 to Saturday 20 March 2027 (the clocks go forward that Sunday), and
// the first week of November, when they go back.
const daysFrom = (first, count = 7) =>
  Array.from({ length: count }, (_, i) => wallFromCalendar(first) + i * DAY_MS);
const WEEK = daysFrom("2027-03-14");
const STAFF = { listed: new Set([1, 2, 3]), shown: [1, 2] };

const entry = (kind, people, start, end) => ({
  kind,
  people,
  start: wallFromCalendar(start),
  end: wallFromCalendar(end),
});
const monday = (from, to) => [`2027-03-15T${from}`, `2027-03-15T${to}`];
const event = (from, to, people = [1]) =>
  entry("event", people, ...monday(from, to));
const away = (from, to, person = 1) =>
  entry("away", [person], ...monday(from, to));

const clock = (ms) => fieldValue(ms).slice(11);
const hours = ({ from, to }) => [from / HOUR_MS, to / HOUR_MS];
const LIMITS = { from: 7 * HOUR_MS, to: 22 * HOUR_MS };
const axis = (drawn) => axisOf(drawn, LIMITS);
const rows = (entries, days = WEEK, staff = STAFF) =>
  staffRows(entries, days, staff);
// The blocks of person 1 on Monday.
const placed = (entries) => {
  const drawn = rows(entries);
  const person = drawn.find((row) => row.id === 1);
  return placeDay(person.days[1], axis(drawn), person.others);
};

describe("the hours of the staff view", () => {
  it("are 8 to 18 when nothing runs outside them", () => {
    expect(hours(axis(rows([])))).toEqual([8, 18]);
    expect(hours(axis(rows([event("10:00", "11:00")])))).toEqual([8, 18]);
  });

  it("widen to the whole hours of the earliest and latest entry shown", () => {
    const early = [event("07:30", "09:00"), away("17:00", "20:15", 2)];

    expect(hours(axis(rows(early)))).toEqual([7, 21]);
  });

  it("never go outside 7 to 22", () => {
    expect(hours(axis(rows([event("05:00", "23:30")])))).toEqual([7, 22]);
  });

  it("keep within the limits given", () => {
    const narrow = { from: 8 * HOUR_MS, to: 20 * HOUR_MS };
    const long = rows([event("05:00", "23:30")]);

    expect(hours(axisOf(long, narrow))).toEqual([8, 20]);
  });

  it("do not count the people left out", () => {
    const third = [event("07:00", "21:00", [3])];

    expect(hours(axis(rows(third)))).toEqual([8, 18]);
  });

  it("do not widen for a whole day, nor for the whole days of a longer absence", () => {
    const whole = entry("away", [1], "2027-03-15", "2027-03-18");

    expect(hours(axis(rows([whole])))).toEqual([8, 18]);
  });

  it("do widen for the first and last day of a longer absence", () => {
    const long = entry("away", [1], "2027-03-15T20:00", "2027-03-17T07:00:00");

    expect(hours(axis(rows([long])))).toEqual([7, 22]);
  });
});

describe("the rows of the staff view", () => {
  const ids = (entries, staff) => rows(entries, WEEK, staff).map((r) => r.id);

  it("are the people asked for, in the order given, with or without entries", () => {
    expect(ids([])).toEqual([1, 2]);
    expect(ids([], { ...STAFF, shown: [3, 1] })).toEqual([3, 1]);
  });

  it("start with the events without anybody, only when there is one", () => {
    expect(ids([event("10:00", "11:00", [0])])).toEqual(["nobody", 1, 2]);
    // a whole week away from the event
    const later = entry("event", [0], "2027-03-22T10:00", "2027-03-22T11:00");
    expect(ids([later])).toEqual([1, 2]);
  });

  it("end with the events of people the staff list does not have", () => {
    const strays = [
      event("10:00", "11:00", [9]),
      event("12:00", "13:00", [null]),
    ];

    const last = rows(strays).at(-1);
    expect(last.id).toBe("unlisted");
    expect(last.days[1]).toHaveLength(2);
  });

  it("take as unlisted an event no row shown holds, with somebody off the list", () => {
    // 3 is on the list and has no row
    const shared = [event("10:00", "11:00", [3, 9])];

    expect(ids(shared)).toEqual([1, 2, "unlisted"]);
    expect(ids(shared, { ...STAFF, shown: [3] })).toEqual([3]);
    expect(ids([event("10:00", "11:00", [3])])).toEqual([1, 2]);
  });

  it("do not take an absence as a stray", () => {
    expect(ids([away("10:00", "11:00", 9)])).toEqual([1, 2]);
  });

  it("show an event of several people in the row of each", () => {
    const [first, second] = rows([event("10:00", "11:00", [1, 2])]);

    expect([first.days[1].length, second.days[1].length]).toEqual([1, 1]);
  });

  it("cut an entry over midnight into its days", () => {
    const night = entry("event", [1], "2027-03-15T21:00", "2027-03-16T09:00");
    const [first] = rows([night]);

    const cut = first.days.map((parts) =>
      parts.map(({ from, to }) => [from / HOUR_MS, to / HOUR_MS]),
    );
    expect(cut.slice(0, 4)).toEqual([[], [[21, 24]], [[0, 9]], []]);
  });

  it("leave out a day that is not shown", () => {
    const weekend = entry("event", [1], "2027-03-14T10:00", "2027-03-14T11:00");
    const weekdays = daysFrom("2027-03-15", 5);

    expect(rows([weekend], weekdays)[0].days.flat()).toEqual([]);
  });
});

describe("the blocks of one day", () => {
  it("are placed as fractions of the hours shown, in the order of time", () => {
    const blocks = placed([event("13:00", "18:00"), away("08:00", "09:00")]);

    expect(blocks.map((b) => [b.entry.kind, b.left, b.right])).toEqual([
      ["away", 0, 0.1],
      ["event", 0.5, 1],
    ]);
  });

  it("are cut to the hours shown, and left out when wholly outside them", () => {
    const blocks = placed([event("05:00", "06:00"), event("21:00", "23:00")]);

    expect(blocks).toHaveLength(1);
    expect(blocks[0].right).toBe(1);
  });

  it("give events that only touch the whole height", () => {
    const blocks = placed([event("09:00", "10:00"), event("10:00", "11:00")]);

    expect(blocks.map((b) => [b.lane, b.lanes])).toEqual([
      [0, 1],
      [0, 1],
    ]);
  });

  it("share the height between events at once, reusing a free share", () => {
    const blocks = placed([
      event("09:00", "12:00"),
      event("09:30", "10:00"),
      event("10:00", "11:00"),
      event("13:00", "14:00"),
    ]);

    expect(blocks.map((b) => [b.lane, b.lanes])).toEqual([
      [0, 2],
      [1, 2],
      [1, 2],
      [0, 1],
    ]);
  });

  it("put the longer of two that start together first", () => {
    const blocks = placed([away("09:00", "10:00"), away("09:00", "17:00")]);

    expect(blocks.map((b) => b.right)).toEqual([0.9, 0.2]);
  });

  it("mark an event over an absence, and leave the absence whole", () => {
    const [absence, over] = placed([
      away("09:00", "12:00"),
      event("11:00", "13:00"),
    ]);

    expect(over.away).toBe(true);
    expect([absence.away, absence.lane, absence.lanes]).toEqual([false, 0, 1]);
  });

  it.each([
    ["after the last hour", ["20:00", "23:00"], ["22:00", "23:30"]],
    ["before the first hour", ["06:00", "09:00"], ["06:00", "07:00"]],
  ])(
    "mark an event over an absence %s",
    (_, [from, to], [awayFrom, awayTo]) => {
      const blocks = placed([away(awayFrom, awayTo), event(from, to)]);

      expect(blocks.map((b) => [b.entry.kind, b.away])).toEqual([
        ["event", true],
      ]);
    },
  );

  it("do not mark an event that only touches an absence", () => {
    const blocks = placed([away("09:00", "11:00"), event("11:00", "13:00")]);

    expect(blocks.map((b) => b.away)).toEqual([false, false]);
  });

  it("fill the day for an entry without hours", () => {
    const whole = entry("away", [1], "2027-03-15", "2027-03-16");
    const blocks = placed([whole]);

    expect([blocks[0].left, blocks[0].right]).toEqual([0, 1]);
  });

  // FullCalendar gives an entry without an end its own length; the times here
  // are those it gives, on the wall.
  it.each([
    ["the clocks go forward", "2027-03-14", "2027-03-14T01:00"],
    ["the clocks go back", "2027-11-07", "2027-11-07T00:30"],
  ])("go by the clock on the wall the night %s", (_, day, night) => {
    const days = daysFrom(day, 1);
    const drawn = rows(
      [
        entry("event", [1], night, `${day}T09:00`),
        entry("event", [1], `${day}T13:00`, `${day}T18:00`),
      ],
      days,
    );
    const [first, second] = placeDay(
      drawn[0].days[0],
      axis(drawn),
      drawn[0].others,
    );

    expect(axis(drawn)).toEqual({ from: 7 * HOUR_MS, to: 18 * HOUR_MS });
    expect(first.right).toBeCloseTo(2 / 11);
    expect(second.left).toBeCloseTo(6 / 11);
    expect(clock(days[0] + second.from)).toBe("13:00");
  });
});

describe("what lies outside the hours", () => {
  // the marks of person 1 on Monday
  const marks = (entries) => {
    const drawn = rows(entries);
    const person = drawn.find((row) => row.id === 1);
    return outsideOf(person.days[1], axis(drawn), person.others).map(
      ({ edge, away: met, ...part }) => [edge, ...hours(part), met],
    );
  };

  it("is marked at the edge it lies beyond, wholly or partly", () => {
    expect(marks([event("05:00", "06:00"), away("21:00", "23:00")])).toEqual([
      ["before", 5, 6, false],
      ["after", 21, 23, false],
    ]);
  });

  it("is marked at both edges when it lies beyond both", () => {
    expect(marks([event("05:00", "23:00")])).toEqual([
      ["before", 5, 23, false],
      ["after", 5, 23, false],
    ]);
  });

  it("says that an event there meets an absence", () => {
    const late = [event("22:00", "23:00"), away("22:30", "23:30")];

    expect(marks(late)).toEqual([
      ["after", 22, 23, true],
      ["after", 22.5, 23.5, false],
    ]);
  });

  it("is nothing within the hours, nor a whole day", () => {
    const whole = entry("away", [1], "2027-03-15", "2027-03-16");

    expect(marks([event("07:00", "22:00"), whole])).toEqual([]);
  });
});

describe("a shift in another space", () => {
  const there = (from, to, person = 1) =>
    entry("elsewhere", [person], ...monday(from, to));

  it("is in the row of its person only, and alone makes no row of its own", () => {
    const drawn = rows([there("10:00", "11:00"), there("10:00", "11:00", 9)]);

    expect(drawn.map((row) => row.id)).toEqual([1, 2]);
    expect(drawn[0].days[1]).toHaveLength(1);
  });

  it("shares the height with an event at the same time, which is marked", () => {
    const [here, other] = placed([
      event("09:00", "12:00"),
      there("11:00", "13:00"),
    ]);

    expect([here.lane, here.lanes, here.elsewhere]).toEqual([0, 2, true]);
    expect([other.lane, other.lanes, other.elsewhere]).toEqual([1, 2, false]);
    expect(here.away).toBe(false);
  });

  it("marks nothing when it only touches an event", () => {
    const blocks = placed([event("09:00", "11:00"), there("11:00", "13:00")]);

    expect(blocks.map((b) => [b.lanes, b.elsewhere])).toEqual([
      [1, false],
      [1, false],
    ]);
  });

  it("widens the hours, and is marked at the edge beyond them", () => {
    const drawn = rows([there("07:00", "23:00")]);

    expect(hours(axis(drawn))).toEqual([7, 22]);
    const marks = outsideOf(drawn[0].days[1], axis(drawn), drawn[0].others);
    expect(marks.map((mark) => mark.edge)).toEqual(["after"]);
  });
});
