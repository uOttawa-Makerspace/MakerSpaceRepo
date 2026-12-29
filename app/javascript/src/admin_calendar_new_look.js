// The new look of the admin calendar, for those who turned it on. Only the week
// view differs: it counts who is away instead of drawing each unavailability,
// and draws events muted (event_look.js). The page draws the rest as before.
import { awayEvents, isAway, tintAway } from "./away_events.js";
import { awayElement } from "./away_list_markup.js";
import { awayWords } from "./away_words.js";
import { eventClick } from "./calendar_helper.js";
import { mutedWeek } from "./event_look.js";
import { fieldValue, wallFromCalendar, wallFromString } from "./wall_time.js";

// Its lists are popovers, which a browser of before 2024 may not have: such a
// browser keeps the look it had.
export const canShowNewLook = () => "showPopover" in HTMLElement.prototype;

// A time of day of the calendar's options ("07:00:00"), in milliseconds after
// midnight.
const sinceMidnight = (time) => wallFromString(`1970-01-01T${time}`);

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

// `page` is the admin-calendar controller.
export function newLook(page) {
  const events = mutedWeek(page);

  return {
    // The calendar options that differ.
    options: {
      defaultRangeSeparator: " – ",
      // The week and the month make different rows of one feed, so the sources
      // are asked at every change of view. They answer from the rows they hold
      // (range_source.js).
      lazyFetching: false,
      views: {
        timeGridWeek: {
          eventContent: (info) =>
            isAway(info.event)
              ? awayNodes(page, info.event)
              : events.eventContent(info),
          eventDidMount(info) {
            if (isAway(info.event)) return tintAway(info);
            page.markDrawn(info);
            events.eventDidMount(info);
          },
        },
      },
    },
    // The unavailabilities as the view shown draws them. `unreadable` are the
    // people whose linked calendar could not be read. A feed may answer after the
    // page was left.
    shape: (rows, range, unreadable) =>
      page.calendar?.view.type === "timeGridWeek"
        ? awayEvents(rows, shownIn(page.calendar, range), unreadable)
        : rows,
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
