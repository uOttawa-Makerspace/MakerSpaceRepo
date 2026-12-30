import { RRule } from "rrule";

import {
  dateValue,
  endOfDateInstant,
  instantToWall,
  wallToInstant,
  ZONE,
} from "./wall_time.js";

/*
 * Repeat rules as they are stored, in Toronto wall-clock time (wall_time.js):
 * "Monday 9:00" stays 9:00 whatever the clock offset on the day. The server
 * expands them (RecurringSeries); this module only writes them.
 */

function stampOf(wallMs) {
  return new Date(wallMs).toISOString().replace(/[-:]|\.\d+Z/g, "");
}

/*
 * The repeat fields of a dialog as they stand; saving compares them with how
 * they were filled, so "update all" keeps the stored repeat unless they were
 * changed. `fields` are the dialog's own: the frequency, the weekday boxes and
 * the end date.
 */
export const repeatShown = ({ frequency, days, until }) =>
  [
    frequency.value,
    days.filter((day) => day.checked).map((day) => day.value),
    until.value,
  ].join("|");

// A weekly repeat needs a day.
export const weeklyWithoutDay = ({ frequency, days }) =>
  frequency.value === "WEEKLY" && days.every((day) => !day.checked);

// Whether a date field is empty or its year is whole: typing one passes through
// 0002, 0020 and 0202.
export const yearWritten = (date) => date === "" || date >= "1000";

// A year still being typed is not judged; the same year in a field that was left
// is.
const beingTyped = (field) =>
  field.matches(":focus") && !yearWritten(field.value);

/*
 * Whether a new repeat ends before its first day, the day of the start. A
 * series being edited (`filled`) may end before the day opened: only the
 * server knows its first day. A year still being typed is not judged yet: the
 * dialog asks again when the field is left.
 */
export const newRepeatEndsBeforeStart = (
  { frequency, until },
  startWall,
  filled,
) =>
  !filled &&
  frequency.value !== "" &&
  until.value !== "" &&
  !beingTyped(until) &&
  until.value < dateValue(startWall);

/*
 * A repeat rule as it is stored: the start as Toronto wall-clock time
 * (DTSTART;TZID=America/Toronto), so the series keeps its clock time across
 * clock changes, and the repeat end as the instant of the last second of
 * `untilDate` ("2026-03-30") in Toronto, a UTC stamp. `options` are the other
 * rrule.js options (freq, byweekday).
 */
export function storedRule(options, startWall, untilDate) {
  const until = untilDate ? new Date(endOfDateInstant(untilDate)) : null;
  const body = new RRule({ ...options, until }).toString();
  // A time the clocks skip or repeat is written as the time it stands for
  const start = stampOf(instantToWall(wallToInstant(startWall)));
  return `DTSTART;TZID=${ZONE}:${start}\n${body}`;
}
