// What the calendar holds, as the staff view reads it: the entries, the days and
// the people. Nothing here makes markup.
import type { Calendar, sliceEvents } from "@fullcalendar/core";

import { timesOf } from "./away_count.js";
import type { CalendarTexts } from "./page_calendar.js";
import type { Entry } from "./staff_blocks.js";
import { DAY_MS, wallFromCalendar } from "./wall_time.js";

export type ViewProps = Parameters<typeof sliceEvents>[0];
type Sliced = Pick<ReturnType<typeof sliceEvents>[number], "def" | "instance">;

// Somebody of the space's staff list, in the order of their names.
export interface Member {
  id: number;
  name: string;
  color: string | null;
}

// A row of one of the calendar's feeds, by what is read of it here.
export interface FeedRow {
  start: string;
  end?: string | null;
  allDay?: boolean;
  extendedProps: {
    unreadableSeries?: boolean;
    userId?: number;
    elsewhere?: { userId: number };
    assignedUsers?: { id: number | null }[];
  };
}

// The rows a feed holds, those the filters hide too, and the range they were
// asked for.
export interface Held {
  rows: FeedRow[];
  range: { startStr: string; endStr: string };
}

// The admin-calendar controller, by what is used of it here.
export interface Page {
  calendar: Calendar;
  calendarTarget: HTMLElement;
  language: string | undefined;
  loading: boolean;
  failedFeeds: Map<string, string[]>;
  texts: {
    nobodyAssigned: string;
    away: { allDay: string };
    staffView: CalendarTexts["staffView"];
  };
  staffValue: Member[];
  staffTargets: HTMLInputElement[];
  staffEventsTargets: HTMLInputElement[];
  eventTypeTargets: HTMLInputElement[];
  unreadableStaffTargets: HTMLElement[];
  rowsByFeed: Record<string, Held>;
  staffHours(): (id: string) => string;
  addTooltip(
    info: { el: HTMLElement; event: { extendedProps: object } },
    text: string,
  ): void;
}

// What the view holds of one event, absence or shift elsewhere.
export interface StaffEntry extends Entry {
  slice: Sliced;
}

// The feeds the rows are made of.
export const FEEDS = ["events", "unavailabilities", "elsewhere"];

// The midnights of the days of a range.
function daysOf({ start, end }: { start: Date; end: Date }) {
  const days: number[] = [];
  for (let day = start.valueOf(); day < end.valueOf(); day += DAY_MS) {
    days.push(day);
  }
  return days;
}

const isWeekday = (day: number) => Boolean(new Date(day).getUTCDay() % 6);

// Whether the feed was asked for the whole of each of the days.
function wasAsked(held: Held | undefined, days: number[]) {
  if (!held) return false;
  const from = wallFromCalendar(held.range.startStr);
  const to = wallFromCalendar(held.range.endStr);
  return days.every((day) => day >= from && day + DAY_MS <= to);
}

// Whether every feed was asked for the whole of the range.
export function allAsked(page: Page, range: { start: Date; end: Date }) {
  const days = daysOf(range);
  return FEEDS.every((feed) => wasAsked(page.rowsByFeed[feed], days));
}

// Whether a row of a feed takes some of that day, by the times the calendar
// draws it with.
function takes(row: FeedRow, day: number) {
  const { start, end } = timesOf(row);
  return start < day + DAY_MS && end > day;
}

// Whether the weekend of a week is empty: none of the feeds this view draws
// (events, absences, shifts in other spaces) has anything on either day,
// whatever the filters hide. Linked calendars, which it does not draw, do not
// count. Not known of a weekend a feed was not asked for, nor while a repeat or
// a linked calendar of somebody cannot be read.
export function isEmptyWeekend(page: Page, range: { start: Date; end: Date }) {
  const days = daysOf(range);
  const weekend = days.filter((day) => !isWeekday(day));
  if (!weekend.length || weekend.length === days.length) return false;
  if (page.unreadableStaffTargets.some((sign) => !sign.hidden)) return false;
  return FEEDS.every((feed) => {
    const held = page.rowsByFeed[feed];
    return (
      wasAsked(held, weekend) &&
      !held.rows.some(
        (row) =>
          row.extendedProps.unreadableSeries ||
          weekend.some((day) => takes(row, day)),
      )
    );
  });
}

// The days the view shows: without the weekend when the calendar's option
// hides it, or when it is empty. The one day of a view is never left out.
export function daysShown(
  page: Page,
  { dateProfile }: ViewProps,
  empty: boolean,
) {
  const days = daysOf(dateProfile.activeRange!);
  const weekdays = days.filter(isWeekday);
  const hidden = !page.calendar.getOption("weekends");
  return hidden || (empty && weekdays.length) ? weekdays : days;
}

// An event of the space, somebody's absence, or a shift in another space.
// Anything else the calendar holds (an imported calendar, the week view's away
// pieces) has no row.
function entryOf(slice: Sliced): StaffEntry | null {
  const { assignedUsers, userId, elsewhere } = slice.def.extendedProps;
  const { start, end } = slice.instance!.range;
  const times = { start: start.valueOf(), end: end.valueOf(), slice };
  if (elsewhere) {
    return { kind: "elsewhere", people: [elsewhere.userId], ...times };
  }
  if (userId !== undefined) {
    return { kind: "away", people: [userId], ...times };
  }
  if (!assignedUsers) return null;
  const people = assignedUsers.map(({ id }: { id: number | null }) => id);
  return { kind: "event", people, ...times };
}

// Everything the calendar holds, past the days shown too.
function stored({ eventStore }: ViewProps) {
  return Object.values(eventStore.instances)
    .map((instance) =>
      entryOf({ def: eventStore.defs[instance.defId], instance }),
    )
    .filter((entry) => entry !== null);
}

// The entries to draw, and the absences and shifts elsewhere an event can meet.
// No view draws a shift elsewhere as an event (admin_calendar_new_look.js), so
// sliceEvents leaves them out: they are read from the store.
export function entriesOf(
  props: ViewProps,
  sliced: ReturnType<typeof sliceEvents>,
) {
  const known = stored(props).filter((entry) => entry.kind !== "event");
  const entries = sliced
    .map(entryOf)
    .filter((entry) => entry !== null)
    .concat(known.filter((entry) => entry.kind === "elsewhere"));
  return { entries, known };
}

// The rows asked for: those ticked in the sidebar under either filter.
export function staffOf(page: Page) {
  const ticked = new Set(
    [...page.staffTargets, ...page.staffEventsTargets]
      .filter((box) => box.checked)
      .map((box) => box.value),
  );
  return {
    listed: new Set(page.staffValue.map(({ id }) => id)),
    shown: page.staffValue
      .filter(({ id }) => ticked.has(String(id)))
      .map(({ id }) => id),
  };
}

// The people a row of a feed is about.
function peopleOf({
  userId,
  elsewhere,
  assignedUsers = [],
}: FeedRow["extendedProps"]) {
  return [userId, elsewhere?.userId, ...assignedUsers.map(({ id }) => id)];
}

// Whether a repeat of somebody cannot be read, in whatever week: it is then
// not known when they are free.
export const hasUnreadableRepeat = (page: Page, id: number) =>
  Object.values(page.rowsByFeed).some(({ rows }) =>
    rows.some(
      ({ extendedProps }) =>
        extendedProps.unreadableSeries && peopleOf(extendedProps).includes(id),
    ),
  );
