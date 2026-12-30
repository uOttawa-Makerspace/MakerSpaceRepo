import interactionPlugin from "@fullcalendar/interaction";
import { Dropdown, Tooltip } from "bootstrap";
import { canShowNewLook, newLook } from "../src/admin_calendar_new_look.js";
import { eventClick, eventCreate } from "../src/calendar_helper.js";
import { closeSaved } from "../src/calendar_dialog.js";
import CalendarFrameController from "../src/calendar_frame_controller.js";
import { element } from "../src/element.js";
import { replaceAddress } from "../src/calendar_address.js";
import { draftQuestion } from "../src/draft_question.js";
import { relabel } from "../src/page_calendar.js";
import { rangeSource, unticked } from "../src/range_source.js";
import { requestJson } from "../src/request_error.js";

// Stimulus defines the target and value accessors at runtime; this tells the
// type checker.
const TypedController = /** @type {new () => CalendarFrameController & {
  dialogTarget: HTMLElement,
  publishDraftsTarget: HTMLElement,
  deleteDraftsTarget: HTMLElement,
  publishDraftsTargets: HTMLElement[],
  deleteDraftsTargets: HTMLElement[],
  allStaffTarget: HTMLInputElement,
  allStaffEventsTarget: HTMLInputElement,
  staffTargets: HTMLInputElement[],
  staffEventsTargets: HTMLInputElement[],
  eventTypeTargets: HTMLInputElement[],
  importedCalendarTargets: HTMLInputElement[],
  viewStartTargets: HTMLInputElement[],
  viewEndTargets: HTMLInputElement[],
  hoursTargets: HTMLElement[],
  unreadableStaffTargets: HTMLElement[],
  unreadableCalendarTargets: HTMLElement[],
  eventsUrlValue: string,
  unavailabilitiesUrlValue: string,
  importedUrlValue: string,
  draftsUrlValue: string,
  newLookValue: boolean,
  stayValue: boolean,
  staffValue: { id: number, name: string, color: string | null }[],
}} */ (/** @type {unknown} */ (CalendarFrameController));

// The admin calendar of a space: events, staff unavailabilities and imported
// calendars, each fetched for the range shown, filtered by the sidebar
// checkboxes (which the address keeps), with each staff member's hours.
export default class extends TypedController {
  static targets = [
    "dialog",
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
    "unreadableStaff",
    "unreadableCalendar",
  ];
  static values = {
    eventsUrl: String,
    unavailabilitiesUrl: String,
    importedUrl: String,
    elsewhereUrl: String,
    draftsUrl: String,
    newLook: Boolean,
    stay: Boolean,
    staff: Array,
  };

  connect() {
    // the open drafts menu, and whether a feed of the calendar is loading
    this.menu = null;
    this.loading = false;
    this.hideConfirms();
    this.paintFilters();
    // what the new look does in its own way, for those who have it
    this.look = this.newLookValue && canShowNewLook() ? newLook(this) : null;
    this.element.classList.toggle("new-look", Boolean(this.look));
    // the rows each feed holds, those the filters hide too, and their range
    this.rowsByFeed = {};
    // the feeds a saved dialog changes
    this.edited = [
      this.eventsSource(),
      this.unavailabilitySource(),
      ...(this.look?.feeds() ?? []),
    ];
    super.connect();
    this.bringIntoView();
  }

  // Not while a message above the calendar is to be read (stay). At once: the
  // page asks for smooth scrolling, and a click aimed at the sidebar while the
  // page is still moving lands on whatever passes under it.
  bringIntoView() {
    if (this.stayValue) return;
    const [top, room] = this.phone?.active
      ? [this.phoneHeadTarget, 8]
      : [this.calendarTarget, 180];
    window.scrollTo({
      top: top.getBoundingClientRect().top + window.scrollY - room,
      behavior: "instant",
    });
  }

  // Only the new look has the layout of a phone.
  phoneAllowed() {
    return Boolean(this.look) && super.phoneAllowed();
  }

  formElement() {
    return this.dialogTarget;
  }

  listEntry(event, day) {
    const { titleAlone, assignedUsers, eventType } = event.extendedProps;
    const names = (assignedUsers ?? [])
      .map(({ id, name }) => (id === 0 ? this.texts.nobodyAssigned : name))
      .filter(Boolean)
      .join(", ");
    return {
      title: titleAlone ?? event.title,
      detail: names,
      away: this.look.awayLabel(event, day),
      opens: Boolean(eventType),
    };
  }

  plugins() {
    return [interactionPlugin, ...(this.look?.plugins ?? [])];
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
      (groups) => groups.flatMap((group) => group.events),
      (rows, range) => {
        this.rowsByFeed.events = { rows, range };
        return this.visibleEvents(rows);
      },
    );
  }

  unavailabilitySource() {
    return rangeSource(
      "unavailabilities",
      this.unavailabilitiesUrlValue,
      (staff) => ({
        rows: staff.flatMap((member) =>
          member.unavailabilities.map((row) => unavailabilityRow(member, row)),
        ),
        // those with a linked calendar that could not be read
        unreadable: staff
          .filter((member) => member.unreadableCalendars)
          .map(({ id, name }) => ({ id, name })),
      }),
      ({ rows, unreadable }, range) => {
        showSigns(this.unreadableStaffTargets, unreadable);
        this.rowsByFeed.unavailabilities = { rows, range };
        const hidden = unticked(this.staffTargets);
        const ticked = (id) => !hidden.has(String(id));
        const kept = rows.filter((row) => ticked(row.extendedProps.userId));
        if (!this.look) return kept;
        return this.look.shape(
          kept,
          range,
          unreadable.filter(({ id }) => ticked(id)),
        );
      },
    );
  }

  importedSource() {
    return rangeSource(
      "imported",
      this.importedUrlValue,
      (calendars) => ({
        rows: calendars.flatMap((calendar) =>
          calendar.events.map((row) => ({ ...row, color: calendar.color })),
        ),
        unreadable: calendars.filter((calendar) => calendar.unreadable),
      }),
      ({ rows, unreadable }) => {
        showSigns(this.unreadableCalendarTargets, unreadable);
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
    this.recount();
  }

  // A page restored from Turbo's cache holds the menus as they were left.
  hideConfirms() {
    [...this.publishDraftsTargets, ...this.deleteDraftsTargets].forEach(
      (toggle) => {
        const confirm = /** @type {HTMLElement | null | undefined} */ (
          toggle.closest("form")?.querySelector("[type=submit]")
        );
        if (confirm) confirm.hidden = true;
      },
    );
  }

  // The day turned under a phone, which nobody did: a drafts menu left open
  // closes, so that its question is asked again before anything is sent.
  dayTurned() {
    [...this.publishDraftsTargets, ...this.deleteDraftsTargets].forEach(
      (toggle) => Dropdown.getInstance(toggle)?.hide(),
    );
  }

  // Asks again for a menu that is open: what it would act on has changed.
  recount() {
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
    this.redrawStaffEvents();
  }

  toggleAllStaffEvents({ target }) {
    this.staffEventsTargets.forEach((box) => (box.checked = target.checked));
    this.redrawStaffEvents();
  }

  toggleEventType() {
    this.redraw("events");
  }

  toggleImportedCalendar() {
    this.redraw("imported");
  }

  // and the shifts elsewhere, for those who have the feed of them
  redrawStaffEvents() {
    this.redraw("events");
    if (this.look) this.redraw("elsewhere");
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
      ...super.calendarOptions(),
      eventContent: (content) => nameOnly(content),
      headerToolbar: {
        left: "prev,next,today toggleEventOverlap",
        center: "title",
        right: `toggleWeekends ${["timeGridWeek", "dayGridMonth", ...(this.look?.views ?? [])]}`,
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
      eventClick: (info) => eventClick(info.event),
      select: (info) => eventCreate(info),
      eventsSet: (events) => this.showHours(events),
      eventSources: [...this.edited, this.importedSource()].map((source) => ({
        ...source,
        ...this.failureHandlers(source.id),
      })),
      ...this.look?.options,
    };
  }

  toggleWeekends() {
    const weekends = !this.calendar.getOption("weekends");
    this.calendar.setOption("weekends", weekends);
    // The range changed with the option, and FullCalendar asks no feed for that.
    this.calendar.refetchEvents();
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
    super.setLoading(isLoading);
    this.loading = isLoading;
    // FullCalendar 6.1.20 calls this before it redraws, in the same call.
    queueMicrotask(() => {
      this.writeQuestion();
      this.look?.settled();
    });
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
          this.language,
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

  // An unavailability is faded and its tooltip says when; any other event
  // takes the frame's colours.
  decorate(info) {
    this.markDrawn(info);
    if (isUnavailability(info.event)) {
      fadeUnavailability(info);
      this.addTooltip(info, withTime(info.timeText, info.event.title));
    } else {
      super.decorate(info);
      this.addTooltip(info);
    }
    if (info.event.extendedProps.isAdminCreated) {
      info.el.classList.add("admin-created-unavailability");
    }
  }

  // A row picked in an away list, which only the new look has.
  openAway({ detail: { id } }) {
    this.look.open(id);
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
    super.showRange();
    this.viewStartTargets.forEach((field) => (field.value = info.startStr));
    this.viewEndTargets.forEach((field) => (field.value = info.endStr));
    const { publishDrafts, deleteDrafts } = this.texts;
    this.publishDraftsTarget.innerText = publishDrafts[info.view.type];
    this.deleteDraftsTarget.innerText = deleteDrafts[info.view.type];
    this.recount();
  }

  // The range whose hours the sidebar's badges and the staff view's rows add up.
  hoursRange() {
    if (this.phone?.active) return this.phone.weekShown();
    const { activeStart, activeEnd } = this.calendar.view;
    return { start: activeStart, end: activeEnd };
  }

  // Each staff member's hours in the events shown that lie within the view (on
  // a phone, within its week, whichever of its views is on).
  showHours(events) {
    const shown = this.withinView(events);
    this.hoursTargets.forEach((badge) => {
      badge.textContent = this.hoursOf(shown, badge.dataset.userId);
    });
  }

  // The same words for any one of them, of the events the calendar holds now
  // (the rows of the staff view).
  staffHours() {
    const shown = this.withinView(this.calendar.getEvents());
    return (userId) => this.hoursOf(shown, userId);
  }

  withinView(events) {
    const { start, end } = this.hoursRange();
    // FullCalendar drops an end that is no later than the start on the Toronto
    // clock (an hour from the first 1:30 of the night the clocks go back): such
    // an event is within the view when its start is.
    return events.filter(
      (event) => event.start >= start && (event.end ?? event.start) <= end,
    );
  }

  // A person's hours in these events, to a tenth of an hour in the page's
  // language. An event's hours are its real length, as the feed sends it: its
  // times on the calendar are clock faces, which skip or repeat an hour on the
  // nights the clocks change.
  hoursOf(events, userId) {
    const total = events
      .filter((event) =>
        event.extendedProps.assignedUsers?.some(
          (user) => String(user.id) === userId,
        ),
      )
      .reduce((sum, event) => sum + event.extendedProps.hours, 0);
    // in whole seconds first, so that the floating sum of 1.45 rounds up
    const tenths = Math.round(Math.round(total * 3600) / 360);
    const hours = (tenths / 10).toLocaleString(this.language);
    return this.texts.hours.replace("{hours}", hours);
  }
}

// Shows the warning sign of each of `unreadable` ({ id }) and hides the others,
// closing a tooltip still open on one: its pointer and focus cannot leave a
// sign that is no longer there.
function showSigns(signs, unreadable) {
  const ids = new Set(unreadable.map(({ id }) => String(id)));
  signs.forEach((sign) => {
    sign.hidden = !ids.has(sign.dataset.id);
    if (sign.hidden) Tooltip.getInstance(sign)?.hide();
  });
}

const isUnavailability = (event) => Boolean(event.extendedProps.staffName);

// FullCalendar's words for an event's hours are empty for a whole day.
const withTime = (timeText, text) => [timeText, text].filter(Boolean).join(" ");

// What an unavailability shows: the staff member's name, after the time in
// month view, where the strip's place does not tell it. The time and whole
// title stay for screen readers, and in the tooltip. Any other event is drawn
// as usual.
function nameOnly({ event, timeText, view }) {
  if (!isUnavailability(event)) return true;
  const { staffName } = event.extendedProps;
  const shown =
    view.type === "dayGridMonth" ? withTime(timeText, staffName) : staffName;
  const whole = withTime(timeText, event.title);
  return {
    domNodes: [
      element("div", { class: "fc-event-title", "aria-hidden": "true" }, shown),
      element("span", { class: "visually-hidden" }, whole),
    ],
  };
}

// Fades an unavailability into the page, in either theme.
function fadeUnavailability({ el, event }) {
  el.style.backgroundColor = `color-mix(in srgb, ${event.backgroundColor} 30%, var(--bs-body-bg))`;
}

// An unavailability row (an occurrence the server expanded) in its staff
// member's colour. Only a stored one carries the type that opens the event
// dialog; one from an external calendar is not editable here.
function unavailabilityRow(member, row) {
  return {
    ...row,
    color: member.color,
    extendedProps: {
      ...row.extendedProps,
      userId: member.id,
      staffName: member.name,
    },
  };
}
