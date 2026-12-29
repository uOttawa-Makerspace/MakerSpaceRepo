import CalendarFrameController from "../src/calendar_frame_controller.js";
import { relabel } from "../src/page_calendar.js";
import { rangeSource } from "../src/range_source.js";

// Stimulus defines the value accessors at runtime; this tells the type checker.
const TypedController = /** @type {new () => CalendarFrameController & {
  feedUrlValue: string,
}} */ (/** @type {unknown} */ (CalendarFrameController));

// The staff work calendar: the shifts, trainings and meetings in the feed of
// the user's space.
export default class extends TypedController {
  static values = { feedUrl: String };

  connect() {
    this.onlyShowMyShifts = false;
    this.feed = rangeSource(
      "shifts",
      this.feedUrlValue,
      (rows) => rows,
      (rows) => this.visibleShifts(rows),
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
  visibleShifts(rows) {
    if (!this.onlyShowMyShifts) return rows;
    return rows.filter((row) => row.extendedProps.hasCurrentUser);
  }

  // Hides the other people's shifts, or shows them all again, in this week and
  // in every week shown after it.
  toggleOthersShifts() {
    const only = (this.onlyShowMyShifts = !this.onlyShowMyShifts);
    this.calendar.refetchEvents();
    const { showAllShifts, showMyShiftsOnly } = this.texts;
    relabel(
      this.calendar,
      "toggleOthersShifts",
      only ? showAllShifts : showMyShiftsOnly,
    );
  }

  decorate(info) {
    super.decorate(info);
    this.addTooltip(info);
  }
}
