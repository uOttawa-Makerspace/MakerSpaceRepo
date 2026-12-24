// @vitest-environment happy-dom
import { describe, expect, it, vi } from "vitest";
import { Calendar } from "@fullcalendar/core";
import timeGridPlugin from "@fullcalendar/timegrid";
import rrulePlugin from "@fullcalendar/rrule";

import { readRule } from "../../../app/javascript/controllers/admin_calendar_controller.js";
import texts from "../../fixtures/files/recurrence_rule_texts.json";

// The browser half of the list of repeat rules the server accepts and refuses
// (spec/validators/recurrence_rule_validator_spec.rb reads the same file).
// `feed` is the text the admin events feed sends for the stored one.
const repeating = (rrule) => ({
  id: "series",
  start: "2027-03-01T10:00:00",
  end: "2027-03-01T11:00:00",
  rrule,
  duration: 3600000,
});
const normal = repeating("DTSTART:20270302T120000\nRRULE:FREQ=WEEKLY;BYDAY=TU");

// The ids and starts the calendar draws for the rows, read as the page reads
// them, over the first `days` days of March 2027.
function drawn(rows, days = 14) {
  const el = document.createElement("div");
  document.body.appendChild(el);
  const calendar = new Calendar(el, {
    plugins: [timeGridPlugin, rrulePlugin],
    timeZone: "America/Toronto",
    initialView: "span",
    views: { span: { type: "timeGrid", duration: { days } } },
    initialDate: "2027-03-01",
    events: rows.map(readRule),
  });
  calendar.render();
  const events = calendar
    .getEvents()
    .map((event) => `${event.id} ${event.startStr}`);
  calendar.destroy();
  return events;
}

describe("a repeat rule the server accepts", () => {
  it.each(texts.accepted)("is read by the browser: $stored", ({ feed }) => {
    const error = vi.spyOn(console, "error");
    const starts = drawn([repeating(feed)], 35); // a month, for a monthly rule

    expect(error).not.toHaveBeenCalled();
    expect(starts.length).toBeGreaterThan(0);
  });
});

describe("a repeat rule the browser cannot read", () => {
  it.each(texts.refused_and_unreadable_by_the_browser)(
    "is drawn once at its own start, beside the other events: $stored",
    ({ feed }) => {
      const error = vi.spyOn(console, "error").mockImplementation(() => {});
      const starts = drawn([
        repeating(feed),
        { ...normal, id: "other" },
      ]).sort();

      expect(error).toHaveBeenCalled();
      expect(starts).toEqual([
        "other 2027-03-02T12:00:00",
        "other 2027-03-09T12:00:00",
        "series 2027-03-01T10:00:00",
      ]);
    },
  );
});
