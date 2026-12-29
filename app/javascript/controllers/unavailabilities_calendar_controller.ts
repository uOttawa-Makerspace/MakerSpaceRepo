import type {
  DateSelectArg,
  EventApi,
  EventClickArg,
  EventInput,
} from "@fullcalendar/core";
import interactionPlugin from "@fullcalendar/interaction";

import { closeSaved } from "../src/calendar_dialog.js";
import CalendarFrameController from "../src/calendar_frame_controller.js";
import { rangeSource } from "../src/range_source.js";
import { editableUnavailability } from "../src/unavailability_event.js";

// The hosts listed in the failed-calendars header: a JSON list of strings and
// nulls, or nothing for a missing, malformed or differently shaped header.
function failedHosts(header: string | null): (string | null)[] {
  try {
    // no header parses as null, which is not a list
    const hosts = JSON.parse(header as string);
    const valid =
      Array.isArray(hosts) &&
      hosts.every((host: unknown) => host === null || typeof host === "string");
    return valid ? hosts : [];
  } catch {
    return [];
  }
}

// What is called on the two outlets.
interface UnavailabilityForm {
  element: HTMLElement;
  openForAdd(options?: { returnFocusTo?: HTMLElement }): void;
  openForEdit(event: ReturnType<typeof editableUnavailability>): void;
  openForRange(range: { start: string; end: string }): void;
}
interface ImportedEventDetails {
  show(event: EventApi, returnFocusTo?: HTMLElement | null): void;
}

// The staff member's own unavailabilities: opens the unavailability dialog
// (the unavailability-form outlet) from the calendar.
export default class extends CalendarFrameController {
  static values = {
    feedUrl: String,
    failureTemplate: String,
    unknownHost: String,
  };
  static outlets = ["unavailability-form", "imported-event-details"];
  declare readonly feedUrlValue: string;
  declare readonly failureTemplateValue: string;
  declare readonly unknownHostValue: string;
  declare readonly unavailabilityFormOutlet: UnavailabilityForm;
  declare readonly importedEventDetailsOutlet: ImportedEventDetails;
  declare feed: ReturnType<typeof rangeSource>;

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
      (events: EventInput[], response: Response) => ({
        events,
        hosts: failedHosts(response.headers.get("X-Failed-Calendars")),
      }),
      ({
        events,
        hosts,
      }: {
        events: EventInput[];
        hosts: (string | null)[];
      }) => {
        this.showUnreadLinks(hosts);
        return events;
      },
    );
  }

  plugins() {
    // the JavaScript frame's `return []` reads as never[]
    return [interactionPlugin] as never[];
  }

  // The dialog saved or deleted: close it and fetch the entries again.
  saved() {
    closeSaved(this.unavailabilityFormOutlet.element);
    this.feed.forget();
    this.calendar!.refetchEvents();
  }

  addUnavailability(event: Event & { currentTarget: HTMLElement }) {
    this.unavailabilityFormOutlet.openForAdd({
      returnFocusTo: event.currentTarget,
    });
  }

  // Only the staff member's own unavailabilities can be edited; an event
  // imported from a calendar feed opens a read-only view of it instead. The
  // element is the one clicked, which gets the focus back when the view closes.
  openEvent(event: EventApi, element: HTMLElement) {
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
  showUnreadLinks(hosts: (string | null)[]) {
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
      eventClick: (info: EventClickArg) => this.openEvent(info.event, info.el),
      select: (info: DateSelectArg) =>
        this.unavailabilityFormOutlet.openForRange({
          start: info.startStr,
          end: info.endStr,
        }),
    };
  }
}
