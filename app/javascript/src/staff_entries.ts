// What the calendar holds, as the staff view reads it: the entries, the days and
// the people. Nothing here makes markup.
import type { Calendar, sliceEvents } from "@fullcalendar/core";

import type { CalendarTexts } from "./page_calendar.js";
import type { Entry } from "./staff_blocks.js";
import { DAY_MS } from "./wall_time.js";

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

// What the view holds of one event or absence.
export interface StaffEntry extends Entry {
  slice: Sliced;
}

// The feeds the rows are made of.
export const FEEDS = ["events", "unavailabilities"];

// The midnights of the days of a range.
function daysOf({ start, end }: { start: Date; end: Date }) {
  const days: number[] = [];
  for (let day = start.valueOf(); day < end.valueOf(); day += DAY_MS) {
    days.push(day);
  }
  return days;
}

const isWeekday = (day: number) => Boolean(new Date(day).getUTCDay() % 6);

// The days the view shows: without the weekend when the calendar's option
// hides it.
export function daysShown(page: Page, { dateProfile }: ViewProps) {
  const days = daysOf(dateProfile.activeRange!);
  return page.calendar.getOption("weekends") ? days : days.filter(isWeekday);
}

// An event of the space or somebody's absence. Anything else the calendar holds (an imported calendar, the week view's away
// pieces) has no row.
function entryOf(slice: Sliced): StaffEntry | null {
  const { assignedUsers, userId } = slice.def.extendedProps;
  const { start, end } = slice.instance!.range;
  const times = { start: start.valueOf(), end: end.valueOf(), slice };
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

// The entries to draw, and the absences an event can meet.
export function entriesOf(
  props: ViewProps,
  sliced: ReturnType<typeof sliceEvents>,
) {
  const known = stored(props).filter((entry) => entry.kind === "away");
  const entries = sliced.map(entryOf).filter((entry) => entry !== null);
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
function peopleOf({ userId, assignedUsers = [] }: FeedRow["extendedProps"]) {
  return [userId, ...assignedUsers.map(({ id }) => id)];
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
