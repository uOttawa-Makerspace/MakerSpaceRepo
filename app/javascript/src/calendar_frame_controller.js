import { Controller } from "@hotwired/stimulus";
import { Tooltip } from "bootstrap";

import { datedByAddress } from "./calendar_address.js";
import { applyEventBackground } from "./calendar_background.js";
import { calendarTexts, pageCalendar } from "./page_calendar.js";

// The title and description are free text, so they go in as text nodes and
// never as markup.
function tooltipContent(title, description) {
  const content = document.createElement("span");
  content.append(title);
  if (description) {
    const note = document.createElement("i");
    note.textContent = description;
    content.append(document.createElement("br"), note);
  }
  return content;
}

// Stimulus defines the target accessors at runtime; this tells the type
// checker.
const TypedController = /** @type {new () => Controller<HTMLElement> & {
  calendarTarget: HTMLElement,
  containerTarget: HTMLElement,
  spinnerTarget: HTMLElement,
  failuresTarget: HTMLElement,
}} */ (/** @type {unknown} */ (Controller));

// What the calendar pages share: a FullCalendar drawn in the frame of
// CalendarComponent and destroyed when the element leaves the page. A page's
// controller extends this one and adds to plugins(), calendarOptions() and
// decorate(); Stimulus merges its targets and values with these.
export default class CalendarFrameController extends TypedController {
  static targets = ["calendar", "container", "spinner", "failures"];

  connect() {
    this.texts = calendarTexts(this.calendarTarget);
    this.calendar = pageCalendar(
      this.calendarTarget,
      datedByAddress(this.calendarOptions()),
      ...this.plugins(),
    );
    this.containerTarget.hidden = false;
    this.spinnerTarget.hidden = true;
    this.calendar.render();
  }

  disconnect() {
    this.calendar?.destroy();
    this.calendar = null;
  }

  // The FullCalendar plugins beside the time and day grids.
  plugins() {
    return [];
  }

  calendarOptions() {
    return {
      initialView: "timeGridWeek",
      eventDidMount: (info) => this.decorate(info),
      eventWillUnmount: (info) => Tooltip.getInstance(info.el)?.dispose(),
    };
  }

  // Gives the event the staff colours.
  decorate(info) {
    applyEventBackground(info.el, info.event.extendedProps.background);
  }

  // A tooltip with the event's title and description, disposed when the
  // event is taken off.
  addTooltip(info) {
    new Tooltip(info.el, {
      title: tooltipContent(
        info.event.title,
        info.event.extendedProps.description,
      ),
      html: true,
      // No fade: Bootstrap finishes a fading hide() later, and breaks if the
      // event was taken off, and its tooltip disposed, in between.
      animation: false,
    });
  }
}
