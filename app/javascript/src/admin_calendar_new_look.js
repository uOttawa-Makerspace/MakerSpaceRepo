// The new look of the admin calendar, for those who turned it on. The week view
// (and a phone's day) counts who is away instead of drawing each
// unavailability, and draws events muted (event_look.ts); a phone's list says
// how many are away beside each event. It also has a view with one row for each
// person (staff_view.ts). The month is drawn as before.
import { awayEvents, isAway, tintAway } from "./away_events.js";
import { awayElement } from "./away_list_markup.js";
import { countAway, mostAway } from "./away_count.js";
import { awayWords } from "./away_words.js";
import { counted } from "./counted.js";
import { PHONE_DAY, PHONE_LIST } from "./calendar_address.js";
import { eventClick } from "./calendar_helper.js";
import { mutedWeek } from "./event_look.js";
import { rangeSource, unticked } from "./range_source.js";
import { staffView } from "./staff_view.js";
import {
  DAY_MS,
  fieldValue,
  sinceMidnight,
  wallFromCalendar,
} from "./wall_time.js";

// Its lists are popovers, which a browser of before 2024 may not have: such a
// browser keeps the look it had.
export const canShowNewLook = () => "showPopover" in HTMLElement.prototype;

// What the week view shows (countAway): the dates its source was asked for, and
// the hours of the calendar's options.
const shownIn = (calendar, { startStr, endStr }) => ({
  start: wallFromCalendar(startStr),
  end: wallFromCalendar(endStr),
  from: sinceMidnight(calendar.getOption("slotMinTime")),
  to: sinceMidnight(calendar.getOption("slotMaxTime")),
});

// The button and list of one away piece.
function awayNodes(page, event) {
  const words = awayWords(event, {
    words: page.texts.away,
    lang: page.language,
    format: (wall, formatter) =>
      page.calendar.formatDate(fieldValue(wall), formatter),
  });
  return { domNodes: [awayElement(words)] };
}

// The bar pieces of the whole days of a range, for the counts of a list. The
// bar of a day shows its own hours of them.
const wholeDays = (rows, shown) =>
  countAway(rows, { ...shown, from: 0, to: DAY_MS }).bar;

// The events of other spaces that keep this space's staff, which only the staff
// view shows: asked when it is shown, answered by nothing in another view, each
// person's by their "Staff events" box. A failure is told only while the view
// is shown.
function elsewhereSource(page) {
  const source = rangeSource(
    "elsewhere",
    page.elsewhereUrlValue,
    (rows) => rows,
    (rows, range) => {
      page.rowsByFeed.elsewhere = { rows, range };
      const hidden = unticked(page.staffEventsTargets);
      return (
        rows
          .filter(
            ({ extendedProps }) =>
              !hidden.has(String(extendedProps.elsewhere.userId)),
          )
          // in the calendar, and drawn by no view as an event
          .map((row) => ({ ...row, display: "none" }))
      );
    },
  );
  const shown = () => page.calendar?.view.type.startsWith("staff");
  return {
    ...source,
    // the calendar asks a source before it has taken the view it changes to
    events: (info, success, failure) =>
      queueMicrotask(() => {
        if (!shown()) return success([]);
        source.events(info, success, (error) =>
          shown() ? failure(error) : success([]),
        );
      }),
  };
}

// `page` is the admin-calendar controller.
export function newLook(page) {
  const events = mutedWeek(page);
  const staff = staffView(page);
  // the pieces the counts of the list are read from
  let listed = [];
  const timeGrid = {
    eventContent: (info) =>
      isAway(info.event)
        ? awayNodes(page, info.event)
        : events.eventContent(info),
    eventDidMount(info) {
      if (isAway(info.event)) return tintAway(info);
      page.markDrawn(info);
      events.eventDidMount(info);
    },
  };

  return {
    // the feeds only this look has
    feeds: () => [elsewhereSource(page)],
    plugins: [staff.plugin],
    // the toolbar's buttons beside the week and the month; staffDay, the same
    // view of one day, is offered by no button
    views: ["staffWeek"],
    // a feed has answered or failed
    settled: staff.settled,
    // The calendar options that differ.
    // A getter: the page reads its words only after this is made.
    get options() {
      return {
        defaultRangeSeparator: " – ",
        buttonText: { staffWeek: page.texts.staffView.button },
        // The week and the month make different rows of one feed, so the sources
        // are asked at every change of view. They answer from the rows they hold
        // (range_source.js).
        lazyFetching: false,
        views: {
          // named so that the address may open them (calendar_address.ts)
          staffWeek: {},
          staffDay: {},
          timeGridWeek: timeGrid,
          [PHONE_DAY]: timeGrid,
        },
      };
    },
    // The unavailabilities as the view shown draws them. `unreadable` are the
    // people whose linked calendar could not be read. A feed may answer after the
    // page was left.
    shape(rows, range, unreadable) {
      const view = page.calendar?.view.type;
      if (view === PHONE_LIST) {
        listed = wholeDays(rows, shownIn(page.calendar, range));
        return rows.map((row) => ({ ...row, display: "none" }));
      }
      return view === "timeGridWeek" || view === PHONE_DAY
        ? awayEvents(rows, shownIn(page.calendar, range), unreadable)
        : rows;
    },
    // How many are away while an event of the list runs, if anybody is.
    awayLabel({ startStr, endStr, allDay }, day) {
      const times = { start: startStr, end: endStr, allDay };
      const most = mostAway(listed, times, day);
      return most ? counted(page.texts.away.count, most, page.language) : "";
    },
    // A row picked in an away list: opened as a click on it would. While a feed
    // loads, the calendar can hold other rows than the list was made of. Only a
    // stored unavailability has a type; an outside calendar picks its own ids.
    open(id) {
      const event = page.calendar
        .getEvents()
        .find(
          ({ id: its, extendedProps }) =>
            its === id && extendedProps.eventType === "unavailability",
        );
      if (event) eventClick(event);
    },
  };
}
