// How many people are away, from the rows of the unavailabilities source.
// Everything is in Toronto wall time (wall_time.js), so a night the clocks
// change counts like any other. A person is counted once, however many of
// their rows cover the same time.
import { DAY_MS, HOUR_MS, startOfDay, wallFromCalendar } from "./wall_time.js";

// A row of the unavailabilities source, by the fields read here.
interface Row {
  start: string;
  end?: string | null;
  allDay?: boolean;
  extendedProps: { userId: number; staffName: string };
}

// The dates shown (wall times) and the hours of a day (milliseconds after
// midnight).
interface Shown {
  start: number;
  end: number;
  from: number;
  to: number;
}

interface Span {
  start: number;
  end: number;
  hasEnd: boolean;
  row: Row;
}

// The part of a span on one day.
interface Cut {
  start: number;
  end: number;
  span: Span;
}

interface Piece {
  start: number;
  end: number;
  people: Set<number>;
  spans: Span[];
}

// The calendar reads no year of more than four digits, and none before year 0.
const isReadable = (value: unknown) => /^\d{4}-/.test(value as string);

// A row's times, by the rules the calendar draws them with: an entry with no
// end it can read, or one not after its start, takes an hour (a day when it is
// all day). `hasEnd` tells such an end from the row's own.
export function timesOf(row: Pick<Row, "start" | "end" | "allDay">) {
  const start = wallFromCalendar(row.start);
  const end = isReadable(row.end) ? wallFromCalendar(row.end as string) : start;
  const hasEnd = end > start;
  const least = row.allDay ? DAY_MS : HOUR_MS;
  return { start, end: hasEnd ? end : start + least, hasEnd };
}

const spanOf = (row: Row): Span => ({ ...timesOf(row), row });

// The midnights of the days shown that a span takes any part of.
function daysOf(span: Span, shown: Shown) {
  const days: number[] = [];
  const end = Math.min(span.end, shown.end);
  let day = startOfDay(Math.max(span.start, shown.start));
  for (; day < end; day += DAY_MS) days.push(day);
  return days;
}

// The spans of each day shown, cut to the hours of a day shown (one outside them
// has no length left, and is in no piece).
function byDay(spans: Span[], shown: Shown) {
  const { from, to } = shown;
  const days = new Map<number, Cut[]>();
  spans.forEach((span) =>
    daysOf(span, shown).forEach((day) => {
      if (!days.has(day)) days.set(day, []);
      const start = Math.max(span.start, day + from);
      const end = Math.min(span.end, day + to);
      days.get(day)!.push({ start, end, span });
    }),
  );
  return days;
}

const peopleIn = (spans: Span[]) =>
  new Set(spans.map(({ row }) => row.extendedProps.userId));

const samePeople = (one: Set<number>, other: Set<number>) =>
  one.size === other.size && [...one].every((person) => other.has(person));

// By start, then by name.
const inOrder = (spans: Span[]) =>
  [...new Set(spans)].sort(
    (a, b) =>
      a.start - b.start ||
      a.row.extendedProps.staffName.localeCompare(
        b.row.extendedProps.staffName,
      ),
  );

// The pieces of one day: cut where the people away change, so that each piece
// lists as many people as it counts.
function piecesOf(cuts: Cut[]) {
  const edges = [...new Set(cuts.flatMap((cut) => [cut.start, cut.end]))].sort(
    (a, b) => a - b,
  );
  return edges.slice(1).reduce<Piece[]>((pieces, end, i) => {
    const start = edges[i];
    const spans = cuts
      .filter((cut) => cut.start <= start && cut.end >= end)
      .map((cut) => cut.span);
    if (spans.length) join(pieces, { start, end, spans });
    return pieces;
  }, []);
}

// Adds a piece, to the one before when it follows on with the same people.
function join(pieces: Piece[], { start, end, spans }: Omit<Piece, "people">) {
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
function wholeDayPiece([start, cuts]: [number, Cut[]]) {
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
export function countAway(rows: Row[], shown: Shown) {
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

// The part of a time on a day, or all of it when no day is given.
function onDay(times: { start: number; end: number }, day?: string) {
  if (!day) return times;
  const midnight = wallFromCalendar(`${day}T00:00:00`);
  const start = Math.max(times.start, midnight);
  return { start, end: Math.min(times.end, midnight + DAY_MS) };
}

// The most away at once while something runs from `start` to `end`, read off
// the pieces of the bar, so that it agrees with them. A piece that ends as it
// starts, or starts as it ends, is not while it runs. With a `day` ("2027-03-16"),
// only what runs on that day is looked at.
export function mostAway(
  bar: { start: number; end: number; count: number }[],
  times: Pick<Row, "start" | "end" | "allDay">,
  day?: string,
) {
  const { start, end } = onDay(timesOf(times), day);
  return bar
    .filter((piece) => piece.start < end && piece.end > start)
    .reduce((most, piece) => Math.max(most, piece.count), 0);
}
