import interactionPlugin from "@fullcalendar/interaction";

import { closeSaved } from "../src/calendar_dialog.js";
import CalendarFrameController from "../src/calendar_frame_controller.js";
import { rangeSource } from "../src/range_source.js";
import { editableUnavailability } from "../src/unavailability_event.js";

// The hosts listed in the failed-calendars header: a JSON list of strings and
// nulls, or nothing for a missing, malformed or differently shaped header.
function failedHosts(header) {
  try {
    const hosts = JSON.parse(header);
    const valid =
      Array.isArray(hosts) &&
      hosts.every((host) => host === null || typeof host === "string");
    return valid ? hosts : [];
  } catch {
    return [];
  }
}

// Stimulus defines the value and outlet accessors at runtime; this tells the
// type checker.
const TypedController = /** @type {new () => CalendarFrameController & {
  failureTemplateValue: string,
  unknownHostValue: string,
  feedUrlValue: string,
  unavailabilityFormOutlet: { element: HTMLElement, openForAdd(options?: { returnFocusTo?: HTMLElement }): void, openForEdit(event: any): void, openForRange(range: { start: string, end: string }): void },
  importedEventDetailsOutlet: { show(event: any, returnFocusTo?: HTMLElement | null): void },
}} */ (/** @type {unknown} */ (CalendarFrameController));

// The staff member's own unavailabilities: opens the unavailability dialog
// (the unavailability-form outlet) from the calendar.
export default class extends TypedController {
  static values = {
    feedUrl: String,
    failureTemplate: String,
    unknownHost: String,
  };
  static outlets = ["unavailability-form", "imported-event-details"];

  connect() {
    this.feed = this.ownFeed();
    super.connect();
  }

  // The staff member's entries, and the linked calendars the answer says it
  // could not load. Only the answer for the range shown is listened to.
  ownFeed() {
    return rangeSource(
      "calendar",
      this.feedUrlValue,
      (events, response) => ({
        events,
        hosts: failedHosts(response.headers.get("X-Failed-Calendars")),
      }),
      ({ events, hosts }) => {
        this.showUnreadLinks(hosts);
        return events;
      },
    );
  }

  plugins() {
    return [interactionPlugin];
  }

  // The dialog saved or deleted: close it and fetch the entries again.
  saved() {
    closeSaved(this.unavailabilityFormOutlet.element);
    this.feed.forget();
    this.calendar.refetchEvents();
  }

  addUnavailability(event) {
    this.unavailabilityFormOutlet.openForAdd({
      returnFocusTo: event.currentTarget,
    });
  }

  // Only the staff member's own unavailabilities can be edited; an event
  // imported from a calendar feed opens a read-only view of it instead. The
  // element is the one clicked, which gets the focus back when the view closes.
  openEvent(event, element) {
    if (event.extendedProps?.eventType === "unavailability") {
      this.unavailabilityFormOutlet.openForEdit(editableUnavailability(event));
    } else {
      this.importedEventDetailsOutlet.show(event, element);
    }
  }

  // The feed names, in a header, the hosts of the linked calendars it could
  // not load (a JSON list; a link whose host could not be read is null). Each
  // is listed as text; nothing is listed when all loaded or the header cannot
  // be read, so the events are never held back by it.
  showUnreadLinks(hosts) {
    this.setFailures(
      "calendar",
      hosts.map((host) =>
        this.failureTemplateValue.replace(
          "{host}",
          () => host ?? this.unknownHostValue,
        ),
      ),
    );
  }

  calendarOptions() {
    return {
      ...super.calendarOptions(),
      headerToolbar: {
        left: "prev,next,today",
        center: "title",
        right: "timeGridWeek,dayGridMonth",
      },
      selectable: true,
      selectMirror: true,
      selectMinDistance: 30,
      events: {
        ...this.feed,
        failure: this.failureHandlers("calendar").failure,
      },
      eventClick: (info) => this.openEvent(info.event, info.el),
      select: (info) =>
        this.unavailabilityFormOutlet.openForRange({
          start: info.startStr,
          end: info.endStr,
        }),
    };
  }
}
