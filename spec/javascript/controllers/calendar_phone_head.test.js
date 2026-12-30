// @vitest-environment happy-dom
import { afterEach, describe, expect, it, onTestFinished } from "vitest";
import { Application } from "@hotwired/stimulus";

import CalendarPhoneHead, {
  weekOf,
} from "../../../app/javascript/controllers/calendar_phone_head_controller.js";

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const days = Array.from(
  { length: 7 },
  () =>
    `<button data-calendar-phone-head-target="day" data-action="calendar-phone-head#day"><span></span><span></span><span></span></button>`,
).join("");

async function boot(lang = "en") {
  document.documentElement.lang = lang;
  document.body.innerHTML = `<div data-controller="calendar-phone-head" data-calendar-phone-head-today-word-value="today">
    <button id="next" data-action="calendar-phone-head#step" data-calendar-phone-head-weeks-param="1"></button>
    <span data-calendar-phone-head-target="month"></span>
    <button id="list" data-calendar-phone-head-target="view" data-action="calendar-phone-head#view" data-calendar-phone-head-view-param="listWeek"></button>
    ${days}
    <button id="today" hidden data-calendar-phone-head-target="todayButton" data-action="calendar-phone-head#toToday"></button>
    <div data-calendar-phone-head-target="announcement"></div></div>`;
  const application = Application.start();
  application.register("calendar-phone-head", CalendarPhoneHead);
  onTestFinished(() => application.stop());
  await settle();
  return document.body.firstElementChild;
}

async function show(head, day, view = "timeGridDay") {
  Object.assign(head.dataset, {
    calendarPhoneHeadTodayValue: "2027-03-15",
    calendarPhoneHeadViewValue: view,
    calendarPhoneHeadDayValue: day,
  });
  await settle();
}

const said = (head) =>
  head.querySelector('[data-calendar-phone-head-target="announcement"]')
    .textContent;
const buttons = (head) => [
  ...head.querySelectorAll('[data-calendar-phone-head-target="day"]'),
];

afterEach(() => document.documentElement.removeAttribute("lang"));

describe("the head of a calendar on a phone", () => {
  it("has the week from its Sunday, over a year's end and a clock change", () => {
    expect(weekOf("2027-01-01")).toEqual([
      "2026-12-27",
      "2026-12-28",
      "2026-12-29",
      "2026-12-30",
      "2026-12-31",
      "2027-01-01",
      "2027-01-02",
    ]);
    expect(weekOf("2027-03-14")[0]).toBe("2027-03-14");
    expect(weekOf("2027-03-20")[0]).toBe("2027-03-14");
  });

  it("draws the month, the days, the day shown, today and the view", async () => {
    const head = await boot();
    await show(head, "2027-03-16");

    expect(
      head.querySelector('[data-calendar-phone-head-target="month"]')
        .textContent,
    ).toBe("March 2027");
    const [sunday, monday, tuesday] = buttons(head);
    expect([...sunday.children].map((part) => part.textContent)).toEqual([
      "S",
      "14",
      "Sunday, March 14",
    ]);
    expect(monday.hasAttribute("data-today")).toBe(true);
    expect(monday.lastElementChild.textContent).toBe("Monday, March 15, today");
    expect(tuesday.getAttribute("aria-current")).toBe("date");
    expect(monday.hasAttribute("aria-current")).toBe(false);
    expect(head.querySelector("#list").getAttribute("aria-pressed")).toBe(
      "false",
    );
    expect(head.querySelector("#list").classList.contains("active")).toBe(
      false,
    );
  });

  it("writes in the browser's language on a page that names none", async () => {
    const head = await boot("");
    await show(head, "2027-03-16");

    const title = new Intl.DateTimeFormat(undefined, {
      month: "long",
      year: "numeric",
      timeZone: "UTC",
    }).format(new Date("2027-03-16"));
    expect(
      head.querySelector('[data-calendar-phone-head-target="month"]')
        .textContent,
    ).toBe(title);
  });

  it("is in the page's language", async () => {
    const head = await boot("fr");
    await show(head, "2027-03-16", "listWeek");

    expect(buttons(head)[0].firstElementChild.textContent).toBe("D");
    expect(head.querySelector("#list").getAttribute("aria-pressed")).toBe(
      "true",
    );
  });

  it("says a new day once, not the first one nor a day drawn again", async () => {
    const head = await boot();
    await show(head, "2027-03-16");
    expect(said(head)).toBe("");

    await show(head, "2027-03-17");
    expect(said(head)).toBe("Wednesday, March 17");

    await show(head, "");
    expect(said(head)).toBe("Wednesday, March 17");
  });

  it("offers the way back to today only while the week shown has none, and keeps the focus", async () => {
    const head = await boot();
    const back = head.querySelector("#today");
    await show(head, "2027-03-16");
    expect(back.hidden).toBe(true);

    await show(head, "2027-03-23");
    expect(back.hidden).toBe(false);
    const picked = [];
    head.addEventListener("calendar-phone-head:choose", ({ detail }) =>
      picked.push(detail),
    );
    back.focus();
    back.click();
    expect(picked).toEqual([{ today: true }]);

    await show(head, "2027-03-15");
    expect(back.hidden).toBe(true);
    expect(document.activeElement).toBe(buttons(head)[1]);
  });

  it("draws the week again when today moves on", async () => {
    const head = await boot();
    await show(head, "2027-03-16");

    head.dataset.calendarPhoneHeadTodayValue = "2027-03-16";
    await settle();

    const [, monday, tuesday] = buttons(head);
    expect(monday.hasAttribute("data-today")).toBe(false);
    expect(monday.lastElementChild.textContent).toBe("Monday, March 15");
    expect(tuesday.hasAttribute("data-today")).toBe(true);
  });

  it("says what was picked", async () => {
    const head = await boot();
    await show(head, "2027-03-16");
    const picked = [];
    head.addEventListener("calendar-phone-head:choose", ({ detail }) =>
      picked.push(detail),
    );

    buttons(head)[3].click();
    head.querySelector("#next").click();
    head.querySelector("#list").click();

    expect(picked).toEqual([
      { date: "2027-03-17" },
      { weeks: 1 },
      { view: "listWeek" },
    ]);
  });
});
