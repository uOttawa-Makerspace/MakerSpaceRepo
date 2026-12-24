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
      (rows) => rows,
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

  // Hides the other people's shifts, or shows them all again.
  toggleOthersShifts() {
    const only = (this.onlyShowMyShifts = !this.onlyShowMyShifts);
    this.calendar.getEvents().forEach((event) => {
      const hide = only && !event.extendedProps.hasCurrentUser;
      event.setProp("display", hide ? "none" : "auto");
    });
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
