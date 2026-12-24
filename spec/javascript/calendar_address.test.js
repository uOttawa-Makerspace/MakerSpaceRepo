// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Turbo } from "@hotwired/turbo-rails";

import {
  keptInAddress,
  namedDay,
  replaceAddress,
} from "../../app/javascript/src/calendar_address.js";

// Wednesday 2026-12-23, 23:30 in Toronto, already the 24th in UTC.
beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date("2026-12-24T04:30:00Z"));
  window.history.replaceState(null, "", "/calendar?other=1");
});

afterEach(() => vi.useRealTimers());

const address = () => window.location.pathname + window.location.search;

// The view FullCalendar hands datesSet: its range, and the calendar's date.
const view = (start, end, date = start) => ({
  currentStart: new Date(start),
  currentEnd: new Date(end),
  calendar: { getDate: () => new Date(date) },
});

describe("namedDay", () => {
  it("reads the day a parameter names, and none from a bad or missing one", () => {
    const params = new URLSearchParams("a=2026-03-02&b=banana&c=");

    expect(namedDay(params, "a")).toEqual(new Date("2026-03-02"));
    expect(namedDay(params, "b")).toBeUndefined();
    expect(namedDay(params, "c")).toBeUndefined();
    expect(namedDay(params, "d")).toBeUndefined();
  });
});

describe("replaceAddress", () => {
  it("changes the address in place, and Turbo knows the new one", () => {
    const steps = window.history.length;

    replaceAddress((params) => params.set("date", "2026-12-14"));

    expect(address()).toBe("/calendar?other=1&date=2026-12-14");
    expect(Turbo.navigator.history.location.href).toBe(window.location.href);
    expect(window.history.state.turbo.restorationIdentifier).toBe(
      Turbo.navigator.restorationIdentifier,
    );
    expect(window.history.length).toBe(steps);
  });
});

describe("keptInAddress", () => {
  it("opens on today in Toronto, or on the day the address names", () => {
    expect(keptInAddress({}).initialDate).toBe("2026-12-23");

    window.history.replaceState(null, "", "/calendar?date=2026-11-09");
    expect(keptInAddress({}).initialDate).toEqual(new Date("2026-11-09"));
  });

  it.each([
    "5",
    "2026",
    "2026-11",
    "11/09/2026",
    "2026-11-09T12:00",
    "2026-13-01",
    "2027-02-31",
  ])(
    "reads date=%s as today, since it is not a real day written YYYY-MM-DD",
    (date) => {
      window.history.replaceState(null, "", `/calendar?date=${date}`);

      expect(keptInAddress({}).initialDate).toBe("2026-12-23");
    },
  );

  it("keeps the other options, and calls their datesSet", () => {
    const datesSet = vi.fn();
    const options = keptInAddress({ selectable: true, datesSet });
    const info = { view: view("2026-12-20", "2026-12-27") };

    options.datesSet(info);

    expect(options.selectable).toBe(true);
    expect(datesSet).toHaveBeenCalledWith(info);
  });

  it("names the calendar's date while the range shown does not hold today", () => {
    const { datesSet } = keptInAddress({});

    datesSet({ view: view("2026-11-01", "2026-12-01", "2026-11-14") });
    expect(address()).toBe("/calendar?other=1&date=2026-11-14");

    datesSet({ view: view("2026-12-24", "2026-12-31") });
    expect(address()).toBe("/calendar?other=1&date=2026-12-24");
  });

  it("opens in the view the address names, and else in the usual one", () => {
    const usual = { initialView: "timeGridWeek" };
    expect(keptInAddress(usual).initialView).toBe("timeGridWeek");

    ["banana", "toString", ""].forEach((name) => {
      window.history.replaceState(null, "", `/calendar?view=${name}`);
      expect(keptInAddress(usual).initialView).toBe("timeGridWeek");
    });

    window.history.replaceState(null, "", "/calendar?view=month");
    expect(keptInAddress(usual).initialView).toBe("dayGridMonth");
  });

  it("names the view only while it is not the usual one", () => {
    const { datesSet } = keptInAddress({ initialView: "timeGridWeek" });
    const month = view("2026-12-01", "2027-01-01", "2026-12-23");

    datesSet({ view: { ...month, type: "dayGridMonth" } });
    expect(address()).toBe("/calendar?other=1&view=month");

    datesSet({
      view: { ...view("2026-12-20", "2026-12-27"), type: "timeGridWeek" },
    });
    expect(address()).toBe("/calendar?other=1");
  });

  it("takes the date out on the current week, from its first day to its last", () => {
    const { datesSet } = keptInAddress({});

    ["2026-12-23", "2026-12-17"].forEach((start) => {
      window.history.replaceState(null, "", "/calendar?date=2026-01-01");
      const end = new Date(start);
      end.setUTCDate(end.getUTCDate() + 7);
      datesSet({ view: view(start, end.toISOString()) });
      expect(address()).toBe("/calendar");
    });

    datesSet({ view: view("2026-12-16", "2026-12-23") });
    expect(address()).toBe("/calendar?date=2026-12-16");
  });
});
