// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

import { textsAttribute } from "./calendar_texts_fixture.js";
import { settle } from "./booking_page_fixture.js";

// The real FullCalendar: which week it draws for the day it is given.
const { default: BookingCalendar } =
  await import("../../../app/javascript/controllers/booking_calendar_controller.js");

let application;

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] });
  // Saturday 2026-12-19, 20:30 in Toronto: Sunday, the next week, in UTC.
  vi.setSystemTime(new Date("2026-12-20T01:30:00Z"));
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => new Response("[]")),
  );
  window.happyDOM.setURL("http://localhost/sub_space_booking?room=4");
  document.documentElement.lang = "en";
});

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

const days = () =>
  [...document.querySelectorAll("th[data-date]")].map((th) =>
    th.getAttribute("data-date"),
  );

describe("the booking calendar without a start in the address", () => {
  it("opens on today's week in Toronto, late on a Saturday too", async () => {
    document.body.innerHTML = `<div data-controller="booking-calendar" ${textsAttribute()}></div>`;
    application = Application.start();
    application.register("booking-calendar", BookingCalendar);
    await settle();

    expect(days()[0]).toBe("2026-12-13");
    expect(days().at(-1)).toBe("2026-12-19");
  });
});
