/*
 * Toronto wall-clock time. Everything here works on wall times written as
 * numbers: the milliseconds since 1970-01-01T00:00 of the wall-clock fields
 * read as if they were UTC (a "wall time"), so nothing depends on the zone of
 * the browser. A real instant appears only at the edges (`wallToInstant`,
 * `instantToWall`). Nothing here needs the repeat library; recurrence.js,
 * which writes repeat rules, does.
 */

export const ZONE = "America/Toronto";
export const HOUR_MS = 60 * 60 * 1000;
export const DAY_MS = 24 * HOUR_MS;

const wallFields = new Intl.DateTimeFormat("en-CA", {
  timeZone: ZONE,
  hourCycle: "h23",
  year: "numeric",
  month: "2-digit",
  day: "2-digit",
  hour: "2-digit",
  minute: "2-digit",
  second: "2-digit",
});

export function instantToWall(instantMs) {
  const part = {};
  for (const { type, value } of wallFields.formatToParts(instantMs)) {
    part[type] = Number(value);
  }
  return Date.UTC(
    part.year,
    part.month - 1,
    part.day,
    part.hour,
    part.minute,
    part.second,
  );
}

function offsetAt(instantMs) {
  return instantToWall(instantMs) - Math.floor(instantMs / 1000) * 1000;
}

/*
 * The instant of a Toronto wall time. A time skipped by the clocks going
 * forward (2:30) is read with the offset from before the change, which gives
 * the same instant as 3:30. A time that happens twice when the clocks go back
 * (1:30) is the first one.
 */
export function wallToInstant(wallMs) {
  const candidates = [wallMs - DAY_MS, wallMs + DAY_MS].map(
    (nearby) => wallMs - offsetAt(nearby),
  );
  const real = candidates.filter((c) => instantToWall(c) === wallMs);
  return real.length > 0 ? Math.min(...real) : candidates[0];
}

/* "2026-03-30T09:30" or "2026-03-30T09:30:00" as a wall time. */
export function wallFromString(value) {
  return Date.parse(`${value.slice(0, 19).padEnd(19, ":00")}Z`);
}

/* A time of day of a calendar's options ("07:00:00"), in milliseconds after
midnight. */
export const sinceMidnight = (time) => wallFromString(`1970-01-01T${time}`);

/* The wall time in a datetime-local form field; an empty field is now. */
export function wallOfField(value) {
  return value ? wallFromString(value) : instantToWall(Date.now());
}

/* A wall time as the calendar takes it ("2026-03-30T09:30:00"). */
export function calendarValue(wallMs) {
  return new Date(wallMs).toISOString().slice(0, 19);
}

/* A wall time as a datetime-local field value ("2026-03-30T09:30"). */
export function fieldValue(wallMs) {
  return calendarValue(wallMs).slice(0, 16);
}

/* A wall time as a date field value ("2026-03-30"). */
export function dateValue(wallMs) {
  return fieldValue(wallMs).slice(0, 10);
}

/*
 * The wall end of a timed calendar entry: its own, or one wall-clock hour after
 * the start when the calendar gives none (it drops an end equal to the start:
 * one real hour from the first 1:30 of the night the clocks go back).
 */
export function wallEnd(endStr, startWall) {
  return endStr ? wallFromCalendar(endStr) : startWall + HOUR_MS;
}

/* The wall time at midnight starting the day of a wall time. */
export function startOfDay(wallMs) {
  return wallMs - (wallMs % DAY_MS);
}

// The Sunday midnight of the week of a wall time.
export function weekStart(wallMs) {
  const midnight = startOfDay(wallMs);
  return midnight - new Date(midnight).getUTCDay() * DAY_MS;
}

const hasOffset = (value) => /(Z|[+-]\d{2}:\d{2})$/.test(value);

/*
 * The wall time of a date the calendar gives. One with an offset (or Z) is an
 * instant. One without is already Toronto wall-clock time: the calendars draw
 * in Toronto. A date alone is its midnight.
 */
export function wallFromCalendar(value) {
  if (hasOffset(value)) return instantToWall(Date.parse(value));
  return wallFromString(value.includes("T") ? value : `${value}T00:00`);
}

/*
 * The instant of a date the calendar gives, read as wallFromCalendar reads it.
 * One with an offset keeps its own instant, so the second 1:30 of the night
 * the clocks go back stays the second one.
 */
export function instantFromCalendar(value) {
  if (hasOffset(value)) return Date.parse(value);
  return wallToInstant(wallFromCalendar(value));
}

/* The instant a series repeating until `date` ("2026-03-30") ends: the last second of that day. */
export function endOfDateInstant(date) {
  return wallToInstant(wallFromString(`${date}T23:59:59`));
}
