// Where the blocks of the staff view go: one row for each person, the days from
// left to right. Times are Toronto wall times (wall_time.js), so a night the
// clocks change is placed by the clock on the wall, as in the week view.
import { DAY_MS, HOUR_MS } from "./wall_time.js";

// An event of the space, an absence, or a shift somebody has in another space.
// `people` holds the ids of those on it: 0 stands for nobody, null for a
// deleted account.
export interface Entry {
  kind: "event" | "away" | "elsewhere";
  start: number;
  end: number;
  people: (number | null)[];
}

// The part of an entry on one day, in milliseconds after its midnight.
export interface Part<E extends Entry = Entry> {
  from: number;
  to: number;
  entry: E;
}

// The hours every day is drawn with, in milliseconds after midnight.
export interface Axis {
  from: number;
  to: number;
}

// What else the person has while an event runs: `away` says they are away,
// `elsewhere` that they are on a shift in another space.
export interface Meets {
  away: boolean;
  elsewhere: boolean;
}

// A part on the axis: `left` and `right` are fractions of the day shown, and
// `lane` of `lanes` is its share of the row's height.
export interface Block<E extends Entry = Entry> extends Part<E>, Meets {
  left: number;
  right: number;
  lane: number;
  lanes: number;
}

// A part that lies, wholly or partly, before or after the hours drawn.
export interface Outside<E extends Entry = Entry> extends Part<E>, Meets {
  edge: "before" | "after";
}

// The staff list: every id of it, and those whose rows are asked for.
export interface Staff {
  listed: Set<number>;
  shown: number[];
}

export interface Row<E extends Entry = Entry> {
  // a person's id, or a row for events that no row shown holds
  id: number | "nobody" | "unlisted";
  // by day, as the days are given
  days: Part<E>[][];
  // the person's absences and shifts elsewhere, whatever day they are on
  others: E[];
}

// shown whatever the entries are
const HOURS = { open: 8, close: 18 };

// The parts of the entries on each of the days (their midnights).
function byDay<E extends Entry>(entries: E[], days: number[]) {
  return days.map((day) =>
    entries
      .filter((entry) => entry.start < day + DAY_MS && entry.end > day)
      .map((entry) => ({
        from: Math.max(entry.start - day, 0),
        to: Math.min(entry.end - day, DAY_MS),
        entry,
      })),
  );
}

// An event without anybody, or one that no row shown holds and that somebody
// off the list is on.
function strayRow(entry: Entry, { listed, shown }: Staff) {
  if (entry.kind !== "event") return null;
  if (entry.people.every((id) => id === 0)) return "nobody";
  if (entry.people.some((id) => shown.includes(id!))) return null;
  return entry.people.some((id) => !listed.has(id!)) ? "unlisted" : null;
}

// "nobody" first and "unlisted" last, each only when it has something on the
// days shown; between them every person asked for, in the order given. `known`
// holds what a person's events can meet, the entries and any further ones.
export function staffRows<E extends Entry>(
  entries: E[],
  days: number[],
  staff: Staff,
  known: E[] = entries,
): Row<E>[] {
  const rowOf = (id: Row["id"], held: E[]) => ({
    id,
    days: byDay(held, days),
    others: known.filter(
      ({ kind, people }) => kind !== "event" && people.includes(id as number),
    ),
  });
  const stray = (id: "nobody" | "unlisted") => {
    const row = rowOf(
      id,
      entries.filter((entry) => strayRow(entry, staff) === id),
    );
    return row.days.some((parts) => parts.length) ? [row] : [];
  };
  return [
    ...stray("nobody"),
    ...staff.shown.map((person) =>
      rowOf(
        person,
        entries.filter((entry) => entry.people.includes(person)),
      ),
    ),
    ...stray("unlisted"),
  ];
}

const isWholeDay = ({ from, to }: Part) => from === 0 && to === DAY_MS;

// Whole hours from the earliest to the latest time of the parts shown, at least
// 8:00 to 18:00 and never outside `limits`. A whole day has no times.
export function axisOf(rows: Row[], limits: Axis): Axis {
  const times = rows
    .flatMap((row) => row.days.flat())
    .filter((part) => !isWholeDay(part))
    .flatMap(({ from, to }) => [from / HOUR_MS, to / HOUR_MS]);
  const earliest = Math.floor(Math.min(HOURS.open, ...times));
  const latest = Math.ceil(Math.max(HOURS.close, ...times));
  return {
    from: Math.max(earliest * HOUR_MS, limits.from),
    to: Math.min(latest * HOUR_MS, limits.to),
  };
}

const overlaps = (one: Part, other: Part) =>
  one.from < other.to && other.from < one.to;

// By start, the longer first, so that a shorter one lies on a longer one.
const inOrder = (a: Part, b: Part) => a.from - b.from || b.to - a.to;

// The parts that run into one another, directly or through others.
function clusters<P extends Part>(parts: P[]) {
  let end = -1;
  return parts.reduce<P[][]>((groups, part) => {
    if (part.from >= end) groups.push([]);
    groups.at(-1)!.push(part);
    end = Math.max(end, part.to);
    return groups;
  }, []);
}

// Events and shifts elsewhere at the same time share the row's height; each
// takes the first lane free at its start.
function lanesOf<P extends Part>(events: P[]) {
  const placed = new Map<P, { lane: number; lanes: number }>();
  clusters(events).forEach((group) => {
    const ends: number[] = [];
    const lanes = group.map((part) => {
      const free = ends.findIndex((end) => end <= part.from);
      const lane = free < 0 ? ends.length : free;
      ends[lane] = part.to;
      return lane;
    });
    group.forEach((part, i) =>
      placed.set(part, { lane: lanes[i], lanes: ends.length }),
    );
  });
  return placed;
}

// Whether an event runs while something else of the kind among `others` does,
// by their whole times: a part of one day does not say what runs past midnight.
function meets({ entry }: Part, others: Entry[]): Meets {
  const during = (kind: Entry["kind"]) =>
    entry.kind === "event" &&
    others.some(
      (other) =>
        other.kind === kind &&
        other.start < entry.end &&
        entry.start < other.end,
    );
  return { away: during("away"), elsewhere: during("elsewhere") };
}

// What a day of a row has beyond the hours shown, to be marked at that edge.
export function outsideOf<E extends Entry>(
  parts: Part<E>[],
  axis: Axis,
  others: Entry[],
): Outside<E>[] {
  return parts
    .filter((part) => !isWholeDay(part))
    .sort(inOrder)
    .flatMap((part) => {
      const edges = [
        ...(part.from < axis.from ? ["before" as const] : []),
        ...(part.to > axis.to ? ["after" as const] : []),
      ];
      const also = meets(part, others);
      return edges.map((edge) => ({ ...part, edge, ...also }));
    });
}

// The blocks of one day of a row, in the order of time. What lies wholly
// outside the hours shown has no block.
export function placeDay<E extends Entry>(
  parts: Part<E>[],
  axis: Axis,
  others: Entry[],
): Block<E>[] {
  const length = axis.to - axis.from;
  const seen = parts
    .filter((part) => overlaps(part, axis as Part))
    .sort(inOrder);
  const lanes = lanesOf(seen.filter((part) => part.entry.kind !== "away"));
  return seen.map((part) => ({
    ...part,
    left: (Math.max(part.from, axis.from) - axis.from) / length,
    right: (Math.min(part.to, axis.to) - axis.from) / length,
    ...(lanes.get(part) ?? { lane: 0, lanes: 1 }),
    ...meets(part, others),
  }));
}
