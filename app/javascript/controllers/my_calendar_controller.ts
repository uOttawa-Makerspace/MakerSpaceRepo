import type { EventMountArg } from "@fullcalendar/core";
import CalendarFrameController from "../src/calendar_frame_controller.js";
import { relabel } from "../src/page_calendar.js";
import type { calendarTexts } from "../src/page_calendar.js";
import { rangeSource } from "../src/range_source.js";

// The part of a shift's row read here (staff/my_calendar#format_event).
interface ShiftRow {
  extendedProps: { hasCurrentUser: boolean };
}

// The staff work calendar: the shifts, trainings and meetings in the feed of
// the user's space.
export default class extends CalendarFrameController {
  static values = { feedUrl: String };
  declare readonly feedUrlValue: string;
  declare onlyShowMyShifts: boolean;
  declare feed: ReturnType<typeof rangeSource>;
  // set by the frame controller as it connects
  declare texts: ReturnType<typeof calendarTexts>;

  connect() {
    this.onlyShowMyShifts = false;
    this.feed = rangeSource(
      "shifts",
      this.feedUrlValue,
      (rows: ShiftRow[]) => rows,
      (rows: ShiftRow[]) => this.visibleShifts(rows),
    );
    super.connect();
  }

  calendarOptions() {
    return {
      ...super.calendarOptions(),
      headerToolbar: {
        left: "prev,next,today toggleOthersShifts toggleEventOverlap",
        center: "title",
        right: "timeGridWeek,dayGridMonth",
      },
      customButtons: {
        toggleOthersShifts: {
          text: this.texts.showMyShiftsOnly,
          click: () => this.toggleOthersShifts(),
        },
      },
      events: { ...this.feed, ...this.failureHandlers("shifts") },
    };
  }

  // The rows drawn: all of them, or only those the user is assigned to.
  visibleShifts(rows: ShiftRow[]) {
    if (!this.onlyShowMyShifts) return rows;
    return rows.filter((row) => row.extendedProps.hasCurrentUser);
  }

  // Hides the other people's shifts, or shows them all again, in this week and
  // in every week shown after it.
  toggleOthersShifts() {
    const only = (this.onlyShowMyShifts = !this.onlyShowMyShifts);
    this.calendar!.refetchEvents();
    const { showAllShifts, showMyShiftsOnly } = this.texts;
    relabel(
      this.calendar!,
      "toggleOthersShifts",
      only ? showAllShifts : showMyShiftsOnly,
    );
  }

  decorate(info: EventMountArg) {
    super.decorate(info);
    this.addTooltip(info);
  }
}
