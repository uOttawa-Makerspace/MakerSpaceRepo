import { describe, expect, it } from "vitest";

import { countAway, mostAway } from "../../../app/javascript/src/away_count.js";
import {
  DAY_MS,
  fieldValue,
  HOUR_MS,
  wallFromCalendar,
} from "../../../app/javascript/src/wall_time.js";

// What the week view shows: these dates, from 7:00 to 22:00.
const dates = (start, end) => ({
  start: wallFromCalendar(start),
  end: wallFromCalendar(end),
  from: 7 * HOUR_MS,
  to: 22 * HOUR_MS,
});
const WEEK = dates("2027-03-14", "2027-03-21");

const row = (userId, start, end, extra = {}) => ({
  start,
  end,
  ...extra,
  extendedProps: { userId, staffName: `Person ${userId}` },
});
const at = (userId, from, to, day = "15") =>
  row(
    userId,
    `2027-03-${day}T${from}:00-04:00`,
    `2027-03-${day}T${to}:00-04:00`,
  );

const clock = (wall) => fieldValue(wall).slice(5).replace("T", " ");
const bar = (rows, shown = WEEK) =>
  countAway(rows, shown).bar.map(({ start, end, count }) => [
    clock(start),
    clock(end),
    count,
  ]);
const days = (rows, shown = WEEK) =>
  countAway(rows, shown).allDay.map(({ start, count }) => [
    clock(start).slice(0, 5),
    count,
  ]);

describe("counting who is away", () => {
  it("cuts overlapping rows where the number changes", () => {
    expect(bar([at(1, "09:00", "12:00"), at(2, "10:00", "14:00")])).toEqual([
      ["03-15 09:00", "03-15 10:00", 1],
      ["03-15 10:00", "03-15 12:00", 2],
      ["03-15 12:00", "03-15 14:00", 1],
    ]);
  });

  const people = (piece) =>
    piece.spans.map((span) => span.row.extendedProps.userId);

  it("cuts where other people take over, though as many are away", () => {
    const rows = [
      at(1, "09:00", "10:00"),
      at(2, "09:00", "11:00"),
      at(3, "10:00", "11:00"),
    ];

    expect(bar(rows)).toEqual([
      ["03-15 09:00", "03-15 10:00", 2],
      ["03-15 10:00", "03-15 11:00", 2],
    ]);
    expect(countAway(rows, WEEK).bar.map(people)).toEqual([
      [1, 2],
      [2, 3],
    ]);
  });

  it("keeps one piece where the same people's entries touch", () => {
    const rows = [at(1, "09:00", "10:00"), at(1, "10:00", "11:00")];
    const [piece] = countAway(rows, WEEK).bar;

    expect(bar(rows)).toEqual([["03-15 09:00", "03-15 11:00", 1]]);
    expect(people(piece)).toEqual([1, 1]);
  });

  it("counts as many people as each piece lists", () => {
    const rows = [
      at(1, "08:30", "09:50"),
      at(2, "08:30", "10:00"),
      at(3, "10:00", "11:20"),
      at(1, "09:00", "10:30"),
    ];

    const { bar: pieces } = countAway(rows, WEEK);
    expect(pieces.map(({ count }) => count)).toEqual([2, 2, 1]);
    expect(pieces.map((piece) => new Set(people(piece)).size)).toEqual([
      2, 2, 1,
    ]);
  });

  it("leaves a gap between rows that do not touch, of two people or of one", () => {
    [1, 2].forEach((other) =>
      expect(
        bar([at(1, "09:00", "10:00"), at(other, "11:00", "12:00")]),
      ).toEqual([
        ["03-15 09:00", "03-15 10:00", 1],
        ["03-15 11:00", "03-15 12:00", 1],
      ]),
    );
  });

  it("counts a person once, however many of their rows overlap, and lists each row once", () => {
    const rows = [at(1, "09:00", "12:00"), at(1, "10:00", "11:00")];
    const [piece] = countAway(rows, WEEK).bar;

    expect(bar(rows)).toEqual([["03-15 09:00", "03-15 12:00", 1]]);
    expect(piece.spans.map((span) => span.row)).toEqual(rows);
  });

  it("lists those away by start, then by name", () => {
    const [, piece] = countAway(
      [
        at(3, "10:00", "12:00"),
        at(2, "10:00", "12:00"),
        at(1, "09:00", "12:00"),
      ],
      WEEK,
    ).bar;

    expect(piece.spans.map((span) => span.row.extendedProps.userId)).toEqual([
      1, 2, 3,
    ]);
  });

  it("splits a row over midnight into its days, within the hours shown", () => {
    expect(
      bar([row(1, "2027-03-15T20:00:00-04:00", "2027-03-17T09:00:00-04:00")]),
    ).toEqual([
      ["03-15 20:00", "03-15 22:00", 1],
      ["03-16 07:00", "03-16 22:00", 1],
      ["03-17 07:00", "03-17 09:00", 1],
    ]);
  });

  it("counts only the dates shown, however far a row runs before or after them", () => {
    const shown = dates("2027-03-15", "2027-03-17");
    const whole = ["03-15", "03-16"];

    [
      ["2027-03-14T20:00:00-04:00", "2027-03-17T09:00:00-04:00"],
      ["1027-03-14T20:00:00-05:17", "9999-12-31T09:00:00-05:00"],
    ].forEach(([start, end]) =>
      expect(bar([row(1, start, end)], shown)).toEqual(
        whole.map((day) => [`${day} 07:00`, `${day} 22:00`, 1]),
      ),
    );
    expect(
      days([row(1, "2027-03-01", "9999-12-31", { allDay: true })], shown),
    ).toEqual(whole.map((day) => [day, 1]));
    expect(bar([at(1, "09:00", "10:00", "14")], shown)).toEqual([]);
    expect(bar([at(1, "09:00", "10:00", "17")], shown)).toEqual([]);
  });

  it("cuts to the hours shown and drops what is outside them", () => {
    expect(bar([at(1, "05:00", "08:00"), at(2, "21:30", "23:00")])).toEqual([
      ["03-15 07:00", "03-15 08:00", 1],
      ["03-15 21:30", "03-15 22:00", 1],
    ]);
    expect(bar([at(1, "05:00", "07:00"), at(2, "22:00", "23:00")])).toEqual([]);
  });

  it("reads the clock faces of a night the clocks change", () => {
    // forward on 2027-03-14, back on 2027-11-07
    const november = dates("2027-11-07", "2027-11-14");
    expect(
      bar(
        [row(1, "2027-03-13T21:00:00-05:00", "2027-03-14T08:00:00-04:00")],
        dates("2027-03-13", "2027-03-15"),
      ),
    ).toEqual([
      ["03-13 21:00", "03-13 22:00", 1],
      ["03-14 07:00", "03-14 08:00", 1],
    ]);
    expect(
      bar(
        [row(1, "2027-11-07T09:00:00-05:00", "2027-11-07T10:00:00-05:00")],
        november,
      ),
    ).toEqual([["11-07 09:00", "11-07 10:00", 1]]);
    expect(
      days([row(1, "2027-11-07", "2027-11-09", { allDay: true })], november),
    ).toEqual([
      ["11-07", 1],
      ["11-08", 1],
    ]);
  });

  it("gives an entry without an end after its start the hour it is drawn with, and says so", () => {
    [
      row(1, "2027-03-15T09:00:00-04:00"),
      at(1, "09:00", "09:00"),
      at(1, "09:00", "08:00"),
      // the calendar reads no year of five digits
      row(1, "2027-03-15T09:00:00-04:00", "20270-03-15T10:00:00-04:00"),
    ].forEach((each) => {
      const [piece] = countAway([each], WEEK).bar;

      expect(bar([each])).toEqual([["03-15 09:00", "03-15 10:00", 1]]);
      expect(piece.spans[0].hasEnd).toBe(false);
    });
    expect(
      countAway([at(1, "09:00", "10:00")], WEEK).bar[0].spans[0].hasEnd,
    ).toBe(true);
  });

  it("gives an all-day entry without an end its whole day", () => {
    const rows = [row(1, "2027-03-15", undefined, { allDay: true })];

    expect(bar(rows)).toEqual([["03-15 07:00", "03-15 22:00", 1]]);
    expect(days(rows)).toEqual([["03-15", 1]]);
  });

  // the calendar draws no such row either
  it("leaves out an entry whose start it cannot read", () => {
    const rows = [
      row(1, "-0001-01-01T00:00:00-05:17", "2099-12-31T00:00:00-05:00"),
      at(2, "09:00", "10:00"),
    ];

    expect(bar(rows)).toEqual([["03-15 09:00", "03-15 10:00", 1]]);
    expect(days(rows)).toEqual([]);
  });

  it("tells two people of one name apart", () => {
    const named = (each) => ({
      ...each,
      extendedProps: { ...each.extendedProps, staffName: "Sam Lee" },
    });

    expect(
      bar([at(1, "09:00", "10:00"), at(2, "09:00", "10:00")].map(named)),
    ).toEqual([["03-15 09:00", "03-15 10:00", 2]]);
  });

  it("counts those away all day in the bar too, and each day of theirs in the all-day row", () => {
    const rows = [
      row(1, "2027-03-15", "2027-03-17", { allDay: true }),
      row(2, "2027-03-16", undefined, { allDay: true }),
      row(2, "2027-03-16", "2027-03-17", { allDay: true }),
      at(1, "09:00", "10:00"),
      at(3, "09:00", "10:00"),
    ];

    expect(days(rows)).toEqual([
      ["03-15", 1],
      ["03-16", 2],
    ]);
    expect(bar(rows)).toEqual([
      ["03-15 07:00", "03-15 09:00", 1],
      ["03-15 09:00", "03-15 10:00", 2],
      ["03-15 10:00", "03-15 22:00", 1],
      ["03-16 07:00", "03-16 22:00", 2],
    ]);
  });

  it("counts each whole day of several over a night the clocks change", () => {
    const rows = [
      row(1, "2027-03-13T00:00:00-05:00", "2027-03-16T00:00:00-04:00"),
    ];

    expect(days(rows, dates("2027-03-07", "2027-03-21"))).toEqual([
      ["03-13", 1],
      ["03-14", 1],
      ["03-15", 1],
    ]);
  });

  // several whole days are sent with times
  it("goes by the times for who is away all day, not by how the feed marks an entry", () => {
    const rows = [
      row(1, "2027-03-15T00:00:00-04:00", "2027-03-18T00:00:00-04:00"),
      row(2, "2027-03-16", "2027-03-17", { allDay: true }),
      row(3, "2027-03-15T09:00:00-04:00", "2027-03-17T17:00:00-04:00"),
    ];

    expect(days(rows)).toEqual([
      ["03-15", 1],
      ["03-16", 3],
      ["03-17", 1],
    ]);
    expect(countAway(rows, WEEK).allDay.map(people)).toEqual([
      [1],
      [1, 3, 2],
      [1],
    ]);
  });
});

// The same numbers worked out the plain way: a look at every quarter of an hour
// of made-up weeks, whose entries start and end on a quarter.
describe("a crowded week", () => {
  const QUARTER = HOUR_MS / 4;
  const [FROM, TO] = [Date.UTC(2027, 3, 4), Date.UTC(2027, 3, 11)];
  // numbers without a pattern, the same in every run
  const numbers = (seed) => (below) =>
    (seed = (seed * 48271) % 2147483647) % below;
  const time = (wall) => `${fieldValue(wall)}:00-04:00`;
  const date = (wall) => fieldValue(wall).slice(0, 10);

  // One entry as the feed sends it, with the times it is drawn with.
  function madeUp(pick) {
    const start = FROM - 2 * DAY_MS + pick(9 * 96) * QUARTER;
    const day = FROM + pick(7) * DAY_MS;
    const length = (1 + pick(16)) * QUARTER;
    const kinds = [
      () => [time(start), time(start + length), start, start + length],
      () => [time(start), time(start + 9 * length), start, start + 9 * length],
      () => [time(day), time(day + 3 * DAY_MS), day, day + 3 * DAY_MS],
      () => [date(day), date(day + 2 * DAY_MS), day, day + 2 * DAY_MS, true],
      () => [date(day), undefined, day, day + DAY_MS, true],
      () => [time(start), time(start - length), start, start + HOUR_MS],
    ];
    const [from, to, begins, ends, allDay] = kinds[pick(kinds.length)]();
    const person = 1 + pick(12);
    return { begins, ends, person, row: row(person, from, to, { allDay }) };
  }

  const names = (list) => [...new Set(list)].sort((a, b) => a - b);
  const awayFor = (entries, from, to) =>
    names(
      entries
        .filter(({ begins, ends }) => begins <= from && ends >= to)
        .map(({ person }) => person),
    );
  const listed = (piece) =>
    names(
      (piece?.spans ?? []).map(({ row: each }) => each.extendedProps.userId),
    );
  const steps = (from, to, step) =>
    Array.from({ length: (to - from) / step }, (_, i) => from + i * step);

  it.each([1, 2, 3, 4, 5, 6])("is counted right (week %i)", (seed) => {
    const pick = numbers(seed * 7919);
    const entries = Array.from({ length: 40 }, () => madeUp(pick));
    const pieces = countAway(
      entries.map((entry) => entry.row),
      { start: FROM, end: TO, from: 7 * HOUR_MS, to: 22 * HOUR_MS },
    );
    const quarters = steps(FROM, TO, DAY_MS).flatMap((day) =>
      steps(day + 7 * HOUR_MS, day + 22 * HOUR_MS, QUARTER),
    );
    const at = (quarter) =>
      pieces.bar.filter(({ start, end }) => start <= quarter && end > quarter);

    expect(quarters.map((quarter) => at(quarter).flatMap(listed))).toEqual(
      quarters.map((quarter) => awayFor(entries, quarter, quarter + QUARTER)),
    );
    expect(
      steps(FROM, TO, DAY_MS).map((day) =>
        listed(pieces.allDay.find(({ start }) => start === day)),
      ),
    ).toEqual(
      steps(FROM, TO, DAY_MS).map((day) => awayFor(entries, day, day + DAY_MS)),
    );
    pieces.bar
      .concat(pieces.allDay)
      .forEach((piece) => expect(piece.count).toBe(listed(piece).length));
    expect(Math.max(...pieces.bar.map(({ count }) => count))).toBeGreaterThan(
      3,
    );
  });
});

describe("the most away while something runs", () => {
  const most = (rows, start, end, extra = {}) =>
    mostAway(countAway(rows, { ...WEEK, from: 0, to: DAY_MS }).bar, {
      start,
      end,
      ...extra,
    });
  const morning = [at(1, "09:00", "10:00"), at(2, "09:30", "11:00")];
  const time = (hour, day = "15") => `2027-03-${day}T${hour}:00-04:00`;

  it("is the highest number of any piece it runs over, not their sum", () => {
    expect(most(morning, time("09:00"), time("12:00"))).toBe(2);
    expect(most(morning, time("10:00"), time("11:00"))).toBe(1);
  });

  it("leaves out a piece that only touches its start or its end", () => {
    expect(most(morning, time("11:00"), time("12:00"))).toBe(0);
    expect(most(morning, time("08:00"), time("09:00"))).toBe(0);
    expect(most(morning, time("10:59"), time("12:00"))).toBe(1);
  });

  it("counts both sides of midnight", () => {
    const rows = [
      row(1, time("23:00"), time("23:30")),
      at(2, "00:00", "01:00", "16"),
      at(3, "00:00", "01:00", "16"),
    ];

    expect(most(rows, time("23:00"), time("01:00", "16"))).toBe(2);
    expect(most(rows, time("23:00"), time("00:00", "16"))).toBe(1);
  });

  it("looks only at the day asked about, of something over several", () => {
    const rows = [at(1, "22:00", "23:00")];
    const bar = countAway(rows, { ...WEEK, from: 0, to: DAY_MS }).bar;
    const night = { start: time("22:00"), end: time("02:00", "16") };

    expect(mostAway(bar, night, "2027-03-15")).toBe(1);
    expect(mostAway(bar, night, "2027-03-16")).toBe(0);
  });

  it("takes an hour for something without an end, and a day for a whole one", () => {
    const rows = [at(1, "09:30", "10:00")];

    expect(most(rows, time("09:00"), "")).toBe(1);
    expect(most(rows, time("08:00"), "")).toBe(0);
    expect(most(rows, "2027-03-15", "", { allDay: true })).toBe(1);
    expect(most(rows, "2027-03-14", "", { allDay: true })).toBe(0);
  });

  it.each([
    ["forward", "2027-03-14", "-05:00", "-04:00"],
    ["back", "2027-11-07", "-04:00", "-05:00"],
  ])(
    "goes by the clock on the night the clocks go %s",
    (_, day, before, after) => {
      const shown = {
        ...dates(day, `${day}T23:59`),
        from: 0,
        to: DAY_MS,
      };
      const rows = [
        row(1, `${day}T00:00:00${before}`, `${day}T03:30:00${after}`),
        row(2, `${day}T03:30:00${after}`, `${day}T05:00:00${after}`),
      ];
      const { bar: pieces } = countAway(rows, shown);
      const during = (from, to) =>
        mostAway(pieces, {
          start: `${day}T${from}:00${after}`,
          end: `${day}T${to}:00${after}`,
        });

      expect(during("03:00", "03:30")).toBe(1);
      expect(during("03:30", "04:00")).toBe(1);
      expect(during("05:00", "06:00")).toBe(0);
    },
  );
});
