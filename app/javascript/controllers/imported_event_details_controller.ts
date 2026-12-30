import { Controller } from "@hotwired/stimulus";
import type { EventApi } from "@fullcalendar/core";
import { Modal } from "bootstrap";

import { DAY_MS, wallFromCalendar } from "../src/wall_time.js";

// A read-only dialog for an event imported from a linked calendar. The
// calendar's own events can be edited; these cannot, so the dialog shows what
// the event holds and the page's explanation. Everything is written as text,
// and it only touches its own element.
export default class extends Controller<HTMLElement> {
  static targets = ["title", "time", "description", "source"];
  static values = {
    sourceTemplate: String,
    sourceUnknown: String,
    allDayLabel: String,
    locale: String,
  };
  declare readonly titleTarget: HTMLElement;
  declare readonly timeTarget: HTMLElement;
  declare readonly descriptionTarget: HTMLElement;
  declare readonly sourceTarget: HTMLElement;
  declare readonly sourceTemplateValue: string;
  declare readonly sourceUnknownValue: string;
  declare readonly allDayLabelValue: string;
  declare readonly localeValue: string;
  declare returnFocusTo: HTMLElement | null;

  connect() {
    this.returnFocusTo = null;
  }

  // The event is the calendar's: its title, Toronto-time start and end
  // strings, all-day flag, and the link host and description it carries.
  // The element given as returnFocusTo gets the focus back when the dialog
  // closes.
  show(calendarEvent: EventApi, returnFocusTo: HTMLElement | null = null) {
    const { sourceHost, description } = calendarEvent.extendedProps;
    this.returnFocusTo = returnFocusTo;

    this.titleTarget.textContent = calendarEvent.title;
    this.timeTarget.textContent = this.timeText(calendarEvent);
    this.descriptionTarget.textContent = description;
    this.descriptionTarget.hidden = !description;
    this.sourceTarget.textContent = sourceHost
      ? this.sourceTemplateValue.replace("{host}", () => sourceHost)
      : this.sourceUnknownValue;

    Modal.getOrCreateInstance(this.element).show();
  }

  returnFocus() {
    this.returnFocusTo?.focus();
    this.returnFocusTo = null;
  }

  timeText({ startStr, endStr, allDay }: EventApi) {
    const start = wallFromCalendar(startStr);
    if (allDay) return this.allDayText(start, endStr);
    const end = endStr ? wallFromCalendar(endStr) : start;
    return this.timedText(start, end);
  }

  // An all-day event's end is the day after its last day.
  allDayText(start: number, endStr: string) {
    const last = endStr ? wallFromCalendar(endStr) - DAY_MS : start;
    const days =
      last > start
        ? `${this.dateText(start)} – ${this.dateText(last)}`
        : this.dateText(start);
    return `${days} · ${this.allDayLabelValue}`;
  }

  timedText(start: number, end: number) {
    const from = this.dateTimeText(start);
    if (end === start) return from;
    const sameDay = this.dateText(start) === this.dateText(end);
    return `${from} – ${sameDay ? this.clockText(end) : this.dateTimeText(end)}`;
  }

  // The wall times count as UTC (see wall_time.js), so they are formatted in
  // UTC.
  dateText(wall: number) {
    return this.format(wall, { dateStyle: "medium" });
  }

  clockText(wall: number) {
    return this.format(wall, { timeStyle: "short" });
  }

  dateTimeText(wall: number) {
    return this.format(wall, { dateStyle: "medium", timeStyle: "short" });
  }

  format(wall: number, options: Intl.DateTimeFormatOptions) {
    const locale = this.localeValue;
    return new Intl.DateTimeFormat(locale, {
      timeZone: "UTC",
      ...options,
    }).format(wall);
  }
}
