import { Controller } from "@hotwired/stimulus";
import rrulePlugin from "@fullcalendar/rrule";
import interactionPlugin from "@fullcalendar/interaction";
import { rrulestr } from "rrule";
import { Tooltip } from "bootstrap";

import { eventClick, eventCreate } from "../src/calendar_helper.js";
import { closeSaved } from "../src/calendar_dialog.js";
import { applyEventBackground } from "../src/calendar_background.js";
import { datedByAddress, replaceAddress } from "../src/calendar_address.js";
import { draftQuestion } from "../src/draft_question.js";
import { calendarTexts, pageCalendar, relabel } from "../src/page_calendar.js";
import { rangeSource, unticked } from "../src/range_source.js";
import { requestJson } from "../src/request_error.js";

// Titles and descriptions come from imported calendars, so they are text, never markup.
const escapeHtml = (text) =>
  String(text).replace(
    /[&<>"']/g,
    (char) =>
      ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[
        char
      ],
  );

// A repeating row's rule as rrule.js writes it back, which is how the page has
// always handed it to the calendar. The row of a rule it cannot read is drawn
// once, at its own start: the calendar's plugin cannot read that rule either.
export function readRule(row) {
  if (!row.rrule) return row;
  try {
    return { ...row, rrule: rrulestr(row.rrule).toString() };
  } catch (error) {
    console.error("Error parsing rrule:", error, row.rrule);
    const once = { ...row };
    delete once.rrule;
    delete once.duration;
    return once;
  }
}

// Stimulus defines the target and value accessors at runtime; this tells the
// type checker.
const TypedController = /** @type {new () => Controller<HTMLElement> & {
  calendarTarget: HTMLElement,
  containerTarget: HTMLElement,
  dialogTarget: HTMLElement,
  spinnerTarget: HTMLElement,
  publishDraftsTarget: HTMLElement,
  deleteDraftsTarget: HTMLElement,
  allStaffTarget: HTMLInputElement,
  allStaffEventsTarget: HTMLInputElement,
  staffTargets: HTMLInputElement[],
  staffEventsTargets: HTMLInputElement[],
  eventTypeTargets: HTMLInputElement[],
  importedCalendarTargets: HTMLInputElement[],
  viewStartTargets: HTMLInputElement[],
  viewEndTargets: HTMLInputElement[],
  hoursTargets: HTMLElement[],
  eventsUrlValue: string,
  unavailabilitiesUrlValue: string,
  importedUrlValue: string,
  draftsUrlValue: string,
}} */ (/** @type {unknown} */ (Controller));

// The admin calendar of a space: events, staff unavailabilities and imported
// calendars, each fetched for the range shown, filtered by the sidebar
// checkboxes (which the address keeps), with each staff member's hours.
export default class extends TypedController {
  static targets = [
    "calendar",
    "container",
    "dialog",
    "spinner",
    "publishDrafts",
    "deleteDrafts",
    "allStaff",
    "allStaffEvents",
    "staff",
    "staffEvents",
    "eventType",
    "importedCalendar",
    "viewStart",
    "viewEnd",
    "hours",
  ];
  static values = {
    eventsUrl: String,
    unavailabilitiesUrl: String,
    importedUrl: String,
    draftsUrl: String,
  };

  connect() {
    // the open drafts menu, and whether a feed of the calendar is loading
    this.menu = null;
    this.loading = false;
    this.paintFilters();
    // the feeds a saved dialog changes
    this.edited = [this.eventsSource(), this.unavailabilitySource()];
    this.texts = calendarTexts(this.calendarTarget);
    this.calendar = pageCalendar(
      this.calendarTarget,
      datedByAddress(this.calendarOptions()),
      rrulePlugin,
      interactionPlugin,
    );
    this.containerTarget.style.display = "block";
    this.spinnerTarget.style.display = "none";
    this.calendar.render();
    // At once: the page asks for smooth scrolling, and a click aimed at the
    // sidebar while the page is still moving lands on whatever passes under it.
    window.scrollTo({
      top: this.calendarTarget.offsetTop - 180,
      behavior: "instant",
    });
  }

  disconnect() {
    this.calendar?.destroy();
    this.calendar = null;
  }

  // The colours come from settings, so the browser's own style parser decides
  // whether one is used.
  paintFilters() {
    this.element.querySelectorAll("input[data-color]").forEach((box) => {
      const input = /** @type {HTMLInputElement} */ (box);
      input.style.backgroundColor = input.dataset.color;
      input.style.borderColor = input.dataset.color;
    });
  }

  eventsSource() {
    return rangeSource(
      "events",
      this.eventsUrlValue,
      (groups) => groups.flatMap((group) => group.events).map(readRule),
      (rows) => this.visibleEvents(rows),
    );
  }

  unavailabilitySource() {
    return rangeSource(
      "unavailabilities",
      this.unavailabilitiesUrlValue,
      (staff) =>
        staff.flatMap((member) =>
          member.unavailabilities.map((row) => unavailabilityRow(member, row)),
        ),
      (rows) => {
        const hidden = unticked(this.staffTargets);
        return rows.filter(
          (row) => !hidden.has(String(row.extendedProps.userId)),
        );
      },
    );
  }

  importedSource() {
    return rangeSource(
      "imported",
      this.importedUrlValue,
      (calendars) =>
        calendars.flatMap((calendar) =>
          calendar.events.map((row) => ({ ...row, color: calendar.color })),
        ),
      (rows) => {
        const hidden = unticked(this.importedCalendarTargets);
        return rows.filter((row) => !hidden.has(row.groupId));
      },
    );
  }

  // An event is shown when its type is ticked and at least one of the staff
  // assigned to it (or "Unassigned") has their events ticked.
  visibleEvents(rows) {
    const types = unticked(this.eventTypeTargets);
    const staff = unticked(this.staffEventsTargets);
    return rows.filter(
      (row) =>
        !types.has(row.extendedProps.eventType) &&
        !row.extendedProps.assignedUsers.every((user) =>
          staff.has(String(user.id)),
        ),
    );
  }

  // The dialog saved or deleted: close it and ask the feeds again, and the
  // server about the drafts of a menu opened meanwhile.
  saved() {
    closeSaved(this.dialogTarget);
    this.edited.forEach((source) => source.forget());
    this.calendar.refetchEvents();
    if (!this.menu) return;
    const { toggle: target, kind } = this.menu;
    this.countDrafts({ target, params: { kind } });
  }

  toggleStaff({ target }) {
    if (!target.checked) this.allStaffTarget.checked = false;
    this.redraw("unavailabilities");
  }

  toggleAllStaff({ target }) {
    this.staffTargets.forEach((box) => (box.checked = target.checked));
    this.redraw("unavailabilities");
  }

  toggleStaffEvents({ target }) {
    if (!target.checked) this.allStaffEventsTarget.checked = false;
    this.redraw("events");
  }

  toggleAllStaffEvents({ target }) {
    this.staffEventsTargets.forEach((box) => (box.checked = target.checked));
    this.redraw("events");
  }

  toggleEventType() {
    this.redraw("events");
  }

  toggleImportedCalendar() {
    this.redraw("imported");
  }

  redraw(sourceId) {
    this.rememberHidden();
    this.calendar.getEventSourceById(sourceId).refetch();
  }

  // The address lists the unticked boxes of each kind, so a reload or a
  // shared link shows the same calendar.
  rememberHidden() {
    replaceAddress((params) => {
      Object.entries({
        hidden_staff: this.staffTargets,
        hidden_staff_events: this.staffEventsTargets,
        hidden_events: this.eventTypeTargets,
        hidden_calendars: this.importedCalendarTargets,
      }).forEach(([param, boxes]) => {
        const hidden = [...unticked(boxes)];
        if (hidden.length) params.set(param, hidden.join(","));
        else params.delete(param);
      });
    });
  }

  calendarOptions() {
    return {
      initialView: "timeGridWeek",
      headerToolbar: {
        left: "prev,next,today toggleEventOverlap",
        center: "title",
        right: "toggleWeekends timeGridWeek,dayGridMonth",
      },
      slotMinTime: "07:00:00",
      slotMaxTime: "22:00:00",
      nowIndicator: true,
      selectable: true,
      selectMirror: true,
      selectMinDistance: 15,
      customButtons: {
        toggleWeekends: {
          text: this.texts.hideWeekends,
          click: () => this.toggleWeekends(),
        },
      },
      eventDidMount: (info) => this.decorate(info),
      eventClick: (info) => eventClick(info.event),
      select: (info) => eventCreate(info),
      datesSet: (info) => this.showRange(info),
      loading: (isLoading) => this.setLoading(isLoading),
      eventsSet: (events) => this.showHours(events),
      eventSources: [...this.edited, this.importedSource()],
    };
  }

  toggleWeekends() {
    const weekends = !this.calendar.getOption("weekends");
    this.calendar.setOption("weekends", weekends);
    relabel(
      this.calendar,
      "toggleWeekends",
      weekends ? this.texts.hideWeekends : this.texts.showWeekends,
    );
  }

  // Says, in the menu of a drafts button as it opens, how many drafts it will
  // act on and how many of those are not on screen. The server is asked each
  // time: the page may not hold every draft, or be up to date. An answer, or a
  // failure, for a menu since closed or opened again is dropped.
  async countDrafts({ target, params: { kind } }) {
    const form = target.closest("form");
    const menu = (this.menu = {
      toggle: target,
      kind,
      ids: null,
      question: form.querySelector("[data-question]"),
      confirm: form.querySelector("[type=submit]"),
    });
    this.writeQuestion();
    try {
      const ids = (await this.draftsOf(form))[kind];
      if (menu !== this.menu) return;
      menu.ids = ids;
      this.writeQuestion();
    } catch (error) {
      console.error(error);
      if (menu !== this.menu) return;
      this.menu = null;
      menu.question.textContent = this.texts.draftQuestion.failed;
    }
  }

  forgetQuestion({ target }) {
    if (this.menu?.toggle === target) this.menu = null;
  }

  // While a feed loads, FullCalendar leaves the earlier events drawn, so what
  // is on screen is not known until it has finished.
  setLoading(isLoading) {
    this.loading = isLoading;
    // FullCalendar 6.1.20 calls this before it redraws, in the same call.
    queueMicrotask(() => this.writeQuestion());
  }

  // The sentence of the open menu. The button that acts is offered only with a
  // sentence that counts at least one draft.
  writeQuestion() {
    if (!this.menu) return;
    const { kind, ids, question, confirm } = this.menu;
    const words = this.texts.draftQuestion;
    const known = ids !== null && !this.loading;
    confirm.hidden = !known || ids.length === 0;
    question.textContent = known
      ? draftQuestion(
          ids.length,
          this.offScreen(ids),
          { ...words[kind], hidden: words.hidden },
          this.element.ownerDocument.documentElement.lang || undefined,
        )
      : words.counting;
  }

  // The drafts of the dates the form will send.
  draftsOf(form) {
    const range = new URLSearchParams(
      ["view_start_date", "view_end_date"].map((name) => [
        name,
        form.querySelector(`[name=${name}]`).value,
      ]),
    );
    return requestJson(
      `${this.draftsUrlValue}?${range}`,
      { headers: { Accept: "application/json" } },
      { requireBody: true },
    );
  }

  // How many of these events the calendar has drawn nothing for.
  offScreen(ids) {
    const drawn = new Set(
      [...this.calendarTarget.querySelectorAll("[data-event-id]")].map(
        (el) => /** @type {HTMLElement} */ (el).dataset.eventId,
      ),
    );
    return ids.filter((id) => !drawn.has(id)).length;
  }

  // Fades the event in, gives it a tooltip and the staff colours.
  decorate(info) {
    this.markDrawn(info);
    requestAnimationFrame(() => info.el.classList.add("fade-in"));
    const { description } = info.event.extendedProps;
    new Tooltip(info.el, {
      title:
        escapeHtml(info.event.title) +
        (description ? `<br><i>${escapeHtml(description)}</i>` : ""),
      html: true,
    });
    applyEventBackground(info.el, info.event.extendedProps.background);
    if (info.event.extendedProps.isAdminCreated) {
      info.el.classList.add("admin-created-unavailability");
    }
  }

  // Names a draft on its element, which offScreen looks for. Only rows of the
  // events feed: an imported calendar picks its own ids.
  markDrawn({ el, event, isMirror }) {
    if (
      !isMirror &&
      event.source?.id === "events" &&
      event.extendedProps.draft
    ) {
      el.dataset.eventId = event.id;
    }
  }

  // Gives the draft buttons the range shown.
  showRange(info) {
    this.viewStartTargets.forEach((field) => (field.value = info.startStr));
    this.viewEndTargets.forEach((field) => (field.value = info.endStr));
    const { publishDrafts, deleteDrafts } = this.texts;
    this.publishDraftsTarget.innerText = publishDrafts[info.view.type];
    this.deleteDraftsTarget.innerText = deleteDrafts[info.view.type];
  }

  // Each staff member's hours in the events shown that lie within the view, to
  // a tenth of an hour in the page's language.
  showHours(events) {
    const { activeStart, activeEnd } = this.calendar.view;
    const shown = events.filter(
      (event) => event.start >= activeStart && event.end <= activeEnd,
    );
    const locale = this.element.ownerDocument.documentElement.lang || undefined;
    this.hoursTargets.forEach((badge) => {
      const time = shown
        .filter((event) =>
          event.extendedProps.assignedUsers?.some(
            (user) => String(user.id) === badge.dataset.userId,
          ),
        )
        .reduce((sum, { start, end }) => sum + (end - start), 0);
      const hours = (Math.round(time / 360000) / 10).toLocaleString(locale);
      badge.textContent = this.texts.hours.replace("{hours}", hours);
    });
  }
}

// An unavailability row (an occurrence the server expanded) in its staff
// member's colour. Only a stored one carries the type that opens the event
// dialog; one from an external calendar is not editable here.
function unavailabilityRow(member, row) {
  return {
    ...row,
    color: member.color,
    extendedProps: { ...row.extendedProps, userId: member.id },
  };
}
