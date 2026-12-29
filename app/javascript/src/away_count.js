// How many people are away, from the rows of the unavailabilities source.
// Everything is in Toronto wall time (wall_time.js), so a night the clocks
// change counts like any other. A person is counted once, however many of
// their rows cover the same time.
import { DAY_MS, HOUR_MS, startOfDay, wallFromCalendar } from "./wall_time.js";

// The calendar reads no year of more than four digits, and none before year 0.
const isReadable = (value) => /^\d{4}-/.test(value);

// A row's times, by the rules the calendar draws them with: an entry with no
// end it can read, or one not after its start, takes an hour (a day when it is
// all day). `hasEnd` tells such an end from the row's own.
function spanOf(row) {
  const start = wallFromCalendar(row.start);
  const end = isReadable(row.end) ? wallFromCalendar(row.end) : start;
  const hasEnd = end > start;
  const least = row.allDay ? DAY_MS : HOUR_MS;
  return { start, end: hasEnd ? end : start + least, hasEnd, row };
}

// The midnights of the days shown that a span takes any part of.
function daysOf(span, shown) {
  const days = [];
  const end = Math.min(span.end, shown.end);
  let day = startOfDay(Math.max(span.start, shown.start));
  for (; day < end; day += DAY_MS) days.push(day);
  return days;
}

// The spans of each day shown, cut to the hours of a day shown (one outside them
// has no length left, and is in no piece).
function byDay(spans, shown) {
  const { from, to } = shown;
  const days = new Map();
  spans.forEach((span) =>
    daysOf(span, shown).forEach((day) => {
      if (!days.has(day)) days.set(day, []);
      const start = Math.max(span.start, day + from);
      const end = Math.min(span.end, day + to);
      days.get(day).push({ start, end, span });
    }),
  );
  return days;
}

const peopleIn = (spans) =>
  new Set(spans.map(({ row }) => row.extendedProps.userId));

const samePeople = (one, other) =>
  one.size === other.size && [...one].every((person) => other.has(person));

// By start, then by name.
const inOrder = (spans) =>
  [...new Set(spans)].sort(
    (a, b) =>
      a.start - b.start ||
      a.row.extendedProps.staffName.localeCompare(
        b.row.extendedProps.staffName,
      ),
  );

// The pieces of one day: cut where the people away change, so that each piece
// lists as many people as it counts.
function piecesOf(cuts) {
  const edges = [...new Set(cuts.flatMap((cut) => [cut.start, cut.end]))].sort(
    (a, b) => a - b,
  );
  return edges.slice(1).reduce((pieces, end, i) => {
    const start = edges[i];
    const spans = cuts
      .filter((cut) => cut.start <= start && cut.end >= end)
      .map((cut) => cut.span);
    if (spans.length) join(pieces, { start, end, spans });
    return pieces;
  }, []);
}

// Adds a piece, to the one before when it follows on with the same people.
function join(pieces, { start, end, spans }) {
  const last = pieces.at(-1);
  const people = peopleIn(spans);
  if (last?.end === start && samePeople(last.people, people)) {
    last.end = end;
    last.spans.push(...spans);
  } else {
    pieces.push({ start, end, people, spans: [...spans] });
  }
}

// The all-day piece of a day, if somebody is away all of it. It goes by the
// times: the feed marks only an entry of exactly one day as all-day.
function wholeDayPiece([start, cuts]) {
  const spans = cuts
    .filter((cut) => cut.end - cut.start === DAY_MS)
    .map((cut) => cut.span);
  if (!spans.length) return [];
  return [{ start, count: peopleIn(spans).size, spans: inOrder(spans) }];
}

// The pieces of the `bar`, which count everybody away at the time, and an
// `allDay` piece for each day somebody is away all day. `shown` holds the dates
// (`start` and `end`, wall times) and the hours of a day (`from` and `to`, in
// milliseconds after midnight). Each piece has the spans of those away in it.
export function countAway(rows, shown) {
  // the calendar draws no row whose start it cannot read
  const spans = rows.filter((row) => isReadable(row.start)).map(spanOf);
  const wholeDays = byDay(spans, { ...shown, from: 0, to: DAY_MS });
  return {
    bar: [...byDay(spans, shown).values()]
      .flatMap(piecesOf)
      .map(({ start, end, people, spans }) => ({
        start,
        end,
        count: people.size,
        spans: inOrder(spans),
      })),
    allDay: [...wholeDays].flatMap(wholeDayPiece),
  };
}
