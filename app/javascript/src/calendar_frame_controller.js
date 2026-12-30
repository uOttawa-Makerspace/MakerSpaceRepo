import { Controller } from "@hotwired/stimulus";
import listPlugin from "@fullcalendar/list";
import { Tooltip } from "bootstrap";

import { keptInAddress } from "./calendar_address.js";
import { applyEventBackground } from "./calendar_background.js";
import { element } from "./element.js";
import { calendarTexts, pageCalendar } from "./page_calendar.js";
import { pageLanguage } from "./page_locale.js";
import { PhoneCalendar } from "./phone_calendar.js";
import { readableText } from "./readable_text.js";

// The title and description are free text, so they go in as text nodes and
// never as markup.
function tooltipContent(title, description) {
  const note = [element("br", {}), element("i", {}, description)];
  return element("span", {}, title, ...(description ? note : []));
}

const textLine = (text) => element("div", {}, text);

// Stimulus defines the target accessors at runtime; this tells the type
// checker.
const TypedController = /** @type {new () => Controller<HTMLElement> & {
  calendarTarget: HTMLElement,
  containerTarget: HTMLElement,
  spinnerTarget: HTMLElement,
  failuresTarget: HTMLElement,
  loadingTarget: HTMLElement,
  phoneHeadTarget: HTMLElement,
  hasPhoneHeadTarget: boolean,
}} */ (/** @type {unknown} */ (Controller));

// What the calendar pages share: a FullCalendar drawn in the frame of
// CalendarComponent and destroyed when the element leaves the page. A page's
// controller extends this one and adds to plugins(), calendarOptions(),
// setLoading(), showRange() and decorate(); Stimulus merges its targets and
// values with these. A page with the head of a phone (the phoneHead target)
// shows a day or a list on one (phone_calendar.ts).
export default class CalendarFrameController extends TypedController {
  static targets = [
    "calendar",
    "container",
    "spinner",
    "failures",
    "loading",
    "phoneHead",
  ];

  connect() {
    // the lines of each feed that could not be loaded
    this.failedFeeds = new Map();
    this.texts = calendarTexts(this.calendarTarget);
    this.phone = this.phoneAllowed() ? new PhoneCalendar(this) : null;
    this.calendar = this.drawCalendar();
    this.containerTarget.hidden = false;
    this.spinnerTarget.hidden = true;
    this.phone?.start(this.calendar);
    this.calendar.render();
  }

  drawCalendar() {
    const options = this.calendarOptions();
    return pageCalendar(
      this.calendarTarget,
      keptInAddress(
        this.phone?.options(options) ?? options,
        this.phone?.active,
        () => Boolean(this.phone?.turning),
      ),
      ...this.plugins(),
      ...(this.phone ? [listPlugin] : []),
    );
  }

  disconnect() {
    this.phone?.stop();
    this.calendar?.destroy();
    this.calendar = null;
  }

  // The page's language, for what the browser writes in it (numbers, plurals); a
  // page that names none is in the browser's.
  get language() {
    return pageLanguage(this.element) || undefined;
  }

  // Whether the page takes the phone's layout on a narrow window.
  phoneAllowed() {
    return this.hasPhoneHeadTarget;
  }

  // The toolbar left on a phone, if any: the head takes its place.
  /** @returns {import("@fullcalendar/core").CalendarOptions["headerToolbar"]} */
  phoneToolbar() {
    return false;
  }

  // The main button of the phone's head, on a page whose calendar chooses
  // times (and names the dialog they open, formElement).
  addOnPhone() {
    this.phone?.add();
  }

  // A day, a week or a view picked in the phone's head.
  choose({ detail }) {
    this.phone?.choose(detail);
  }

  // What a row of the phone's list says of an event, and whether a press on it
  // opens anything.
  listEntry(event) {
    return { title: event.extendedProps.titleAlone ?? event.title };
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
      loading: (isLoading) => this.setLoading(isLoading),
      // bound, so that a page's own is given FullCalendar's info
      datesSet: this.showRange.bind(this),
    };
  }

  // Another view or range is shown. FullCalendar counts the range of a feed that
  // failed as fetched, so it would not ask again for a week or view of it. Each
  // feed whose request failed is asked; one that answered is redrawn from what
  // it holds. A page's own takes FullCalendar's words for what is shown
  // (datesSet).
  showRange() {
    this.failedFeeds.forEach((lines, feed) => {
      if (lines.length) this.calendar.getEventSourceById(feed)?.refetch();
    });
  }

  // Shows the sign over the calendar while a feed is on its way.
  setLoading(isLoading) {
    this.loadingTarget.hidden = !isLoading;
  }

  // The status line: what each feed that failed is missing, until that feed
  // answers again (an empty list).
  setFailures(feed, lines) {
    this.failedFeeds.set(feed, lines);
    const all = [...this.failedFeeds.values()].flat();
    this.failuresTarget.replaceChildren(...all.map(textLine));
    this.failuresTarget.hidden = all.length === 0;
  }

  // What a feed's source is given so that its failure is told, under the name
  // the calendar's words have for it.
  failureHandlers(feed) {
    return {
      success: () => this.setFailures(feed, []),
      failure: () => this.setFailures(feed, [this.texts.loadFailed[feed]]),
    };
  }

  // Gives the event the staff colours, and text that reads on them.
  decorate(info) {
    applyEventBackground(info.el, info.event.extendedProps.background);
    readableText(info.el);
  }

  // A tooltip with the event's title (or the one given) and description,
  // disposed when the event is taken off.
  addTooltip(info, title = info.event.title) {
    new Tooltip(info.el, {
      title: tooltipContent(title, info.event.extendedProps.description),
      html: true,
      // No fade: Bootstrap finishes a fading hide() later, and breaks if the
      // event was taken off, and its tooltip disposed, in between.
      animation: false,
    });
  }
}
