// The week view of the new look does not draw unavailabilities one by one: it
// draws how many people are away, as a narrow bar at the start of each day and
// a count in the all-day row. Each piece is a button with a list of who
// (away_words.js, away_list_markup.js).
import { countAway } from "./away_count.js";
import { calendarValue, dateValue } from "./wall_time.js";

const MINUTE_MS = 60 * 1000;

export const isAway = (event) => Boolean(event.extendedProps.away);

// The rows stay in the calendar, undrawn, so that the list can open one as a
// click on it would. `shown` is what the week view shows (countAway). An all-day
// piece is drawn as an event, which would take the keys meant for its button
// (`interactive`). Each piece carries `unreadable`, the people ({ id, name })
// whose linked calendar could not be read, for its list to name.
export function awayEvents(rows, shown, unreadable) {
  const { bar, allDay } = countAway(rows, shown);
  return [
    ...rows.map((row) => ({ ...row, display: "none" })),
    ...bar.map((piece) => ({
      start: calendarValue(piece.start),
      end: calendarValue(piece.end),
      display: "background",
      ...awayPiece({ ...piece, unreadable }, shortness(piece)),
    })),
    ...allDay.map((piece) => ({
      start: dateValue(piece.start),
      allDay: true,
      interactive: false,
      ...awayPiece({ ...piece, unreadable }),
    })),
  ];
}

// The class of a piece too short for its number. It goes by the time, not the
// box: FullCalendar draws a piece at least 15px high, and the next one covers
// what that adds.
function shortness({ start, end }) {
  const minutes = (end - start) / MINUTE_MS;
  if (minutes < 15) return ["away-tiny"];
  return minutes < 25 ? ["away-small"] : [];
}

const awayPiece = (away, classNames = []) => ({
  classNames: ["away-piece", ...classNames],
  extendedProps: { away },
});

// The more people away, the stronger the tint, up to the strongest one the
// number still reads on.
export function tintAway({ el, event }) {
  const share = Math.min(15 + 8 * event.extendedProps.away.count, 70);
  el.style.setProperty("--away-share", `${share}%`);
}
