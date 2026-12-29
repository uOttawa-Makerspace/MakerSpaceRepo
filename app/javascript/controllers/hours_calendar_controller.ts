import type { Calendar, CalendarOptions } from "@fullcalendar/core";
import { Controller } from "@hotwired/stimulus";

import { calendarTexts, pageCalendar } from "../src/page_calendar.js";
import { rangeSource, unticked } from "../src/range_source.js";

// Below this width the calendar shows fewer days.
const NARROW_WIDTH = 1000;

// What open_hours sends: a source for each calendar, whose rows carry its id
// as their groupId (StaffNeededCalendar#feed_sources).
interface HoursRow {
  groupId: string;
}
interface HoursCalendar {
  color: string;
  events: HoursRow[];
}

// The opening hours of the spaces: the hours the server sends for the days
// shown, with a checkbox per space (from the server) that hides or shows its
// hours. The hours page shows a week and an all-day row, the home page fewer
// days; a narrow window shows fewer again. With no space there is no calendar
// (the server says so in its place).
export default class extends Controller<HTMLElement> {
  static targets = ["calendar", "filter"];
  static values = { feedUrl: String, week: Boolean };
  declare readonly calendarTarget: HTMLElement;
  declare readonly filterTargets: HTMLInputElement[];
  declare readonly hasFilterTarget: boolean;
  declare readonly feedUrlValue: string;
  declare readonly weekValue: boolean;
  // not drawn when no space has hours
  declare calendar: Calendar | null | undefined;

  connect() {
    if (!this.hasFilterTarget) return;
    this.filterTargets.forEach((box) => {
      box.style.backgroundColor = box.dataset.color!;
      box.style.borderColor = box.dataset.color!;
    });
    this.calendar = pageCalendar(this.calendarTarget, this.calendarOptions());
    this.calendar.render();
  }

  disconnect() {
    this.calendar?.destroy();
    this.calendar = null;
  }

  redraw() {
    this.calendar!.getEventSourceById("hours")!.refetch();
  }

  viewForWidth() {
    const narrow = window.innerWidth < NARROW_WIDTH;
    if (this.weekValue) return narrow ? "timeGridThreeDay" : "timeGridSevenDay";
    return narrow ? "timeGridTwoDay" : "timeGridFiveDay";
  }

  fitView() {
    const view = this.viewForWidth();
    if (this.calendar!.view.type !== view) this.calendar!.changeView(view);
  }

  hoursSource() {
    return rangeSource(
      "hours",
      this.feedUrlValue,
      (calendars: HoursCalendar[]) =>
        calendars.flatMap((calendar) =>
          calendar.events.map((row) => ({ ...row, color: calendar.color })),
        ),
      (rows: HoursRow[]) => {
        const hidden = unticked(this.filterTargets);
        return rows.filter((row) => !hidden.has(row.groupId));
      },
    );
  }

  calendarOptions(): CalendarOptions {
    return {
      initialView: this.viewForWidth(),
      views: {
        timeGridTwoDay: { type: "timeGrid", duration: { days: 2 } },
        timeGridThreeDay: { type: "timeGrid", duration: { days: 3 } },
        timeGridFiveDay: { type: "timeGrid", duration: { days: 5 } },
        timeGridSevenDay: { type: "timeGridWeek" },
      },
      headerToolbar: { left: "prev", center: "title", right: "next" },
      buttonHints: calendarTexts(this.calendarTarget).daysButtonHints,
      eventSources: [this.hoursSource()],
      expandRows: true,
      contentHeight: "auto",
      stickyHeaderDates: false,
      nowIndicator: true,
      slotEventOverlap: false,
      allDaySlot: this.weekValue,
      slotMinTime: "08:00:00",
      slotMaxTime: "22:00:00",
      slotDuration: "01:00:00",
      slotLabelInterval: "01:00:00",
      eventTimeFormat: {
        hour: "2-digit",
        minute: "2-digit",
        meridiem: "short",
      },
      windowResize: () => this.fitView(),
    };
  }
}
