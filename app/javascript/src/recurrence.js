import { RRule } from "rrule";

import {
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
