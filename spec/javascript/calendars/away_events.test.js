// @vitest-environment happy-dom
import { describe, expect, it } from "vitest";

import {
  awayEvents,
  isAway,
  tintAway,
} from "../../../app/javascript/src/away_events.js";
import {
  HOUR_MS,
  wallFromCalendar,
} from "../../../app/javascript/src/wall_time.js";

const SHOWN = {
  start: wallFromCalendar("2027-03-14"),
  end: wallFromCalendar("2027-03-21"),
  from: 7 * HOUR_MS,
  to: 22 * HOUR_MS,
};
const row = (userId, start, end, extra) => ({
  id: `row-${userId}`,
  start: `2027-03-15T${start}:00-04:00`,
  end: `2027-03-15T${end}:00-04:00`,
  extendedProps: { userId, staffName: `Person ${userId}` },
  ...extra,
});
const rows = [
  row(1, "10:00", "11:00"),
  row(2, "10:30", "11:00"),
  row(3, "", "", { start: "2027-03-15", end: "2027-03-16", allDay: true }),
];

describe("the rows the week view is given", () => {
  it("keeps each unavailability as it is, undrawn", () => {
    const kept = awayEvents(rows, SHOWN).filter((each) => !isAway(each));

    expect(kept).toEqual(rows.map((each) => ({ ...each, display: "none" })));
  });

  it("draws a background piece for each count, and one in the all-day row, which takes no keys", () => {
    const pieces = awayEvents(rows, SHOWN).filter(isAway);

    expect(
      pieces.map(({ extendedProps, ...piece }) => [
        extendedProps.away.count,
        piece,
      ]),
    ).toEqual([
      ...[
        [1, "07:00:00", "10:00:00"],
        [2, "10:00:00", "10:30:00"],
        [3, "10:30:00", "11:00:00"],
        [1, "11:00:00", "22:00:00"],
      ].map(([count, start, end]) => [
        count,
        {
          start: `2027-03-15T${start}`,
          end: `2027-03-15T${end}`,
          display: "background",
          classNames: ["away-piece"],
        },
      ]),
      [
        1,
        {
          start: "2027-03-15",
          allDay: true,
          interactive: false,
          classNames: ["away-piece"],
        },
      ],
    ]);
  });

  it("draws a piece to the second", () => {
    const [, piece] = awayEvents(
      [
        row(1, "", "", {
          start: "2027-03-15T10:00:15-04:00",
          end: "2027-03-15T10:00:45-04:00",
        }),
      ],
      SHOWN,
    );

    expect([piece.start, piece.end]).toEqual([
      "2027-03-15T10:00:15",
      "2027-03-15T10:00:45",
    ]);
  });

  it("marks a piece too short for its number", () => {
    const classes = (minutes) =>
      awayEvents([row(1, "08:00", `08:${minutes}`)], SHOWN).at(-1).classNames;

    expect(classes(10)).toEqual(["away-piece", "away-tiny"]);
    expect(classes(15)).toEqual(["away-piece", "away-small"]);
    expect(classes(20)).toEqual(["away-piece", "away-small"]);
    expect(classes(25)).toEqual(["away-piece"]);
  });

  it("tints a piece by how many are away, up to a limit", () => {
    const share = (count) => {
      const el = document.createElement("div");
      tintAway({ el, event: { extendedProps: { away: { count } } } });
      return el.style.getPropertyValue("--away-share");
    };

    expect([share(1), share(4), share(40)]).toEqual(["23%", "47%", "70%"]);
  });
});
