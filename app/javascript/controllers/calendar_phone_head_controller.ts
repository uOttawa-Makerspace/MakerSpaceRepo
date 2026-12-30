import { Controller } from "@hotwired/stimulus";
import type { ActionEvent } from "@hotwired/stimulus";

import { DAY_MS, dateValue, weekStart } from "../src/wall_time.js";
import { pageLanguage } from "../src/page_locale.js";

// The head of a calendar on a phone (CalendarPhoneHeadComponent). It draws the
// month, the views, the week's days and the way back to today from its values,
// which the calendar's controller writes, and dispatches
// "calendar-phone-head:choose" with the view, the date, the weeks or today. A
// change of day is read out once.

// The seven days of the week of a day ("2027-03-16"), from its Sunday.
export function weekOf(day: string) {
  const sunday = weekStart(Date.parse(`${day}T00:00:00Z`));
  return Array.from({ length: 7 }, (_, i) => dateValue(sunday + i * DAY_MS));
}

// A date as the language writes it. Dates here are days, read as UTC.
const written = (
  day: string,
  lang: string | undefined,
  options: Intl.DateTimeFormatOptions,
) =>
  new Intl.DateTimeFormat(lang, { ...options, timeZone: "UTC" }).format(
    new Date(`${day}T00:00:00Z`),
  );

export default class extends Controller<HTMLElement> {
  static targets = ["month", "view", "day", "announcement", "todayButton"];
  static values = {
    day: String,
    view: String,
    today: String,
    todayWord: String,
  };
  declare readonly monthTarget: HTMLElement;
  declare readonly viewTargets: HTMLElement[];
  declare readonly dayTargets: HTMLElement[];
  declare readonly announcementTarget: HTMLElement;
  declare readonly todayButtonTarget: HTMLButtonElement;
  declare readonly dayValue: string;
  declare readonly viewValue: string;
  declare readonly todayValue: string;
  declare readonly todayWordValue: string;

  get language() {
    return pageLanguage(this.element) || undefined;
  }

  dayValueChanged(day: string, before: string | undefined) {
    if (!day) return;
    this.monthTarget.textContent = written(day, this.language, {
      month: "long",
      year: "numeric",
    });
    this.drawWeek();
    if (before) this.announcementTarget.textContent = this.spoken(day);
  }

  // A page left open overnight is told of the new day.
  todayValueChanged() {
    this.drawWeek();
  }

  drawWeek() {
    if (!this.dayValue) return;
    const week = weekOf(this.dayValue);
    week.forEach((date, i) => this.drawDay(this.dayTargets[i], date));
    this.drawTodayButton(week.indexOf(this.todayValue));
  }

  // Offered while the week shown has no today. Once it goes, the focus it had
  // is on today.
  drawTodayButton(today: number) {
    const button = this.todayButtonTarget;
    const focused = document.activeElement === button;
    button.hidden = today >= 0;
    if (button.hidden && focused) this.dayTargets[today].focus();
  }

  viewValueChanged(view: string) {
    this.viewTargets.forEach((button) => {
      const on = button.dataset.calendarPhoneHeadViewParam === view;
      button.setAttribute("aria-pressed", String(on));
      button.classList.toggle("active", on);
    });
  }

  spoken(date: string) {
    return written(date, this.language, {
      weekday: "long",
      month: "long",
      day: "numeric",
    });
  }

  drawDay(button: HTMLElement, date: string) {
    const [letter, number, name] = button.children;
    letter.textContent = written(date, this.language, { weekday: "narrow" });
    number.textContent = String(Number(date.slice(8)));
    const isToday = date === this.todayValue;
    name.textContent = isToday
      ? `${this.spoken(date)}, ${this.todayWordValue}`
      : this.spoken(date);
    button.dataset.date = date;
    button.toggleAttribute("data-today", isToday);
    if (date === this.dayValue) button.setAttribute("aria-current", "date");
    else button.removeAttribute("aria-current");
  }

  day({ currentTarget }: Event & { currentTarget: HTMLElement }) {
    this.choose({ date: currentTarget.dataset.date });
  }

  step({ params: { weeks } }: ActionEvent) {
    this.choose({ weeks });
  }

  view({ params: { view } }: ActionEvent) {
    this.choose({ view });
  }

  toToday() {
    this.choose({ today: true });
  }

  choose(detail: object) {
    this.dispatch("choose", { detail });
  }
}
