import { describe, expect, it } from "vitest";

import { countAway } from "../../../app/javascript/src/away_count.js";
import { awayWords } from "../../../app/javascript/src/away_words.js";
import {
  fieldValue,
  HOUR_MS,
  wallFromCalendar,
} from "../../../app/javascript/src/wall_time.js";
import { CALENDAR_TEXTS } from "./calendar_texts_fixture.js";

const SHOWN = {
  start: wallFromCalendar("2027-03-14"),
  end: wallFromCalendar("2027-03-21"),
  from: 7 * HOUR_MS,
  to: 22 * HOUR_MS,
};
const context = (lang) => ({
  words: CALENDAR_TEXTS[lang].away,
  lang,
  // the calendar's own formatting: a weekday, a day, or a time of day, in
  // English with "am" or "pm" where that is asked for
  format(wall, { weekday, month, meridiem }) {
    if (weekday) {
      return new Date(wall).toLocaleDateString(lang, {
        weekday,
        timeZone: "UTC",
      });
    }
    if (month) return fieldValue(wall).slice(5, 10);
    const half = fieldValue(wall).slice(11, 13) < "12" ? "am" : "pm";
    const isSaid = lang === "en" && meridiem === "short";
    return `${fieldValue(wall).slice(11)}${isSaid ? half : ""}`;
  },
});
// An unavailability of Bob's, and one of Ann's external calendar, which has no record to edit.
const bobs = (props, times = {}) => ({
  id: 7,
  start: "2027-03-15T10:00:00-04:00",
  end: "2027-03-15T11:00:00-04:00",
  color: "#0f0",
  ...times,
  extendedProps: {
    userId: 6,
    staffName: "Bob",
    eventType: "unavailability",
    ...props,
  },
});
const anns = (props, times = {}) => ({
  id: "ext@1",
  start: "2027-03-15T10:00:00-04:00",
  end: "2027-03-15T11:00:00-04:00",
  color: "#f00",
  ...times,
  extendedProps: { userId: 5, staffName: "Ann", ...props },
});
// What the first piece of the bar says, and the first of the all-day row.
const said = (rows, lang = "en") => {
  const [away] = countAway(rows, SHOWN).bar;
  return awayWords({ allDay: false, extendedProps: { away } }, context(lang));
};
const saidAllDay = (rows, lang = "en") => {
  const [away] = countAway(rows, SHOWN).allDay;
  return awayWords({ allDay: true, extendedProps: { away } }, context(lang));
};
const HOLIDAY = { start: "2027-03-15", end: "2027-03-16", allDay: true };

describe("what an away piece says", () => {
  it("counts the people and names the day and times", () => {
    const { text, name, heading } = said([bobs(), anns()]);

    expect(text).toBe("2");
    expect(name).toBe("2 people away on Monday, 10:00am to 11:00am");
    expect(heading).toBe("Away, 10:00am to 11:00am");
  });

  it("says so for a whole day, in the words shown", () => {
    const { text, name, heading } = saidAllDay([anns({}, HOLIDAY)]);

    expect(text).toBe("1 away");
    expect(name).toBe("1 away on Monday, all day");
    expect(heading).toBe("Away all day");
  });

  it("is in the page's language", () => {
    expect(said([bobs()], "fr").name).toBe(
      "1 personne absente lundi, de 10:00 à 11:00",
    );
    expect(saidAllDay([bobs({}, HOLIDAY)], "fr").name).toBe(
      "1 absence lundi, toute la journée",
    );
  });
});

describe("the list of an away piece", () => {
  it("names each person once, with each of their entries, their times and why", () => {
    const rows = [
      bobs({ title: "Busy", description: "Room 1" }),
      anns({ title: "Lab" }),
      bobs({}, { id: 8, end: "2027-03-15T12:00:00-04:00" }),
    ];

    expect(said(rows).people()).toEqual([
      {
        name: "Ann",
        color: "#f00",
        entries: [
          {
            id: "ext@1",
            time: "10:00am – 11:00am",
            reason: "Lab",
            editable: false,
          },
        ],
      },
      {
        name: "Bob",
        color: "#0f0",
        entries: [
          {
            id: 7,
            time: "10:00am – 11:00am",
            reason: "Busy · Room 1",
            editable: true,
          },
          { id: 8, time: "10:00am – 12:00pm", reason: "", editable: true },
        ],
      },
    ]);
  });

  const time = (times) => said([bobs({}, times)]).people()[0].entries[0].time;

  it("lists two people of one name apart", () => {
    const names = said([bobs(), anns({ staffName: "Bob" })])
      .people()
      .map(({ name, entries }) => [name, entries.length]);

    expect(names).toEqual([
      ["Bob", 1],
      ["Bob", 1],
    ]);
  });

  it("says the days of an entry that runs past one", () => {
    expect(time({ end: "2027-03-16T11:00:00-04:00" })).toBe(
      "03-15, 10:00am – 03-16, 11:00am",
    );
    expect(time({ end: "2027-03-16T00:00:00-04:00" })).toBe(
      "10:00am – 00:00am",
    );
    expect(time({ start: "2027-03-15T00:00:00-04:00" })).toBe(
      "00:00am – 11:00am",
    );
  });

  it("says no hours for whole days, however they are sent", () => {
    const midnights = (from, to) => ({
      start: `2027-03-${from}T00:00:00-04:00`,
      end: `2027-03-${to}T00:00:00-04:00`,
    });

    expect(time(HOLIDAY)).toBe("All day");
    expect(time({ ...HOLIDAY, end: "2027-03-17" })).toBe("03-15 – 03-16");
    expect(time(midnights(15, 16))).toBe("All day");
    expect(time(midnights(15, 18))).toBe("03-15 – 03-17");
  });

  it("says only the start of an entry without an end", () => {
    expect(time({ end: undefined })).toBe("10:00am");
  });
});

describe("who a list may leave out", () => {
  const dana = { id: 9, name: "Dana D." };
  const note = (unreadable, lang = "en") => {
    const [away] = countAway([bobs()], SHOWN).bar;
    const piece = {
      allDay: false,
      extendedProps: { away: { ...away, unreadable } },
    };
    return awayWords(piece, context(lang)).notCounted;
  };

  it("names those whose linked calendar could not be read", () => {
    expect(note([dana])).toBe(
      "Not counted: Dana D., who has a linked calendar that cannot be read.",
    );
    expect(note([{ id: 8, name: "Zed $&" }, dana])).toBe(
      "Not counted: Dana D. and Zed $&, who have linked calendars that cannot be read.",
    );
    expect(note([dana], "fr")).toBe(
      "Hors décompte : Dana D., dont un calendrier lié ne peut pas être lu.",
    );
  });

  it("says nothing when there is nobody to name, or the piece counts them", () => {
    expect(note(undefined)).toBe("");
    expect(note([])).toBe("");
    expect(note([{ id: 6, name: "Bob" }])).toBe("");
  });
});
