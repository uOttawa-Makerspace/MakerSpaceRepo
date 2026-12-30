// The words of an away piece and of its list, in the page's language.
import { counted } from "./counted.js";
import { startOfDay } from "./wall_time.js";

const filled = (text, values) =>
  Object.entries(values).reduce(
    // by a function, so that a "$" in a value stays itself
    (result, [name, value]) => result.replace(`%{${name}}`, () => value),
    text,
  );

const TIME = { hour: "numeric", minute: "2-digit", meridiem: "short" };
const DATE = { month: "short", day: "numeric" };
const WEEKDAY = { weekday: "long" };

const isMidnight = (wall) => startOfDay(wall) === wall;

// The times of one row (also a block of the staff view): its own, however much
// of them the piece covers. Whole days have no hours, and a row that runs past
// its first day says the days too.
export function rowTimes({ start, end, hasEnd }, { words, format }) {
  const last = end - 1;
  const isOneDay = startOfDay(last) === startOfDay(start);
  if (isMidnight(start) && isMidnight(end)) {
    if (isOneDay) return words.allDay;
    return `${format(start, DATE)} – ${format(last, DATE)}`;
  }
  const at = (wall) =>
    isOneDay
      ? format(wall, TIME)
      : `${format(wall, DATE)}, ${format(wall, TIME)}`;
  return hasEnd ? `${at(start)} – ${at(end)}` : at(start);
}

// One stored row or external entry: its times and why.
function entry(span, context) {
  const { id, extendedProps } = span.row;
  const { title, description, eventType } = extendedProps;
  return {
    id,
    time: rowTimes(span, context),
    reason: [title, description].filter(Boolean).join(" · "),
    // only a stored one opens the event dialog
    editable: Boolean(eventType),
  };
}

// The rows of a piece by person, each person once.
function byPerson(spans, context) {
  const people = new Map();
  spans.forEach((span) => {
    const { userId, staffName } = span.row.extendedProps;
    const person = people.get(userId) ?? {
      name: staffName,
      color: span.row.color,
      entries: [],
    };
    person.entries.push(entry(span, context));
    people.set(userId, person);
  });
  return [...people.values()];
}

function barWords({ start, end, count }, { words, lang, format }) {
  const times = { start: format(start, TIME), end: format(end, TIME) };
  const people = counted(words.people, count, lang);
  const day = format(start, WEEKDAY);
  return {
    text: count.toLocaleString(lang),
    name: filled(words.name, { people, day, ...times }),
    heading: filled(words.heading, times),
  };
}

function allDayWords({ start, count }, { words, lang, format }) {
  const text = counted(words.count, count, lang);
  const day = format(start, WEEKDAY);
  return {
    text,
    name: filled(words.allDayName, { count: text, day }),
    heading: words.headingAllDay,
  };
}

// The last line of a list: who it may leave out, by name, because their linked
// calendar could not be read. Nobody the piece counts is among them.
function notCounted({ spans, unreadable = [] }, { words, lang }) {
  const listed = new Set(spans.map(({ row }) => row.extendedProps.userId));
  const names = unreadable
    .filter(({ id }) => !listed.has(id))
    .map(({ name }) => name)
    .sort((a, b) => a.localeCompare(b, lang));
  if (!names.length) return "";
  const list = new Intl.ListFormat(lang).format(names);
  return filled(counted(words.notCounted, names.length, lang), { names: list });
}

// What the button and list of one piece say. `context` holds the page's words
// and language and the calendar's `format(wall, formatter)`. `people` is asked
// for when the list opens.
export function awayWords({ allDay, extendedProps: { away } }, context) {
  return {
    ...(allDay ? allDayWords : barWords)(away, context),
    notCounted: notCounted(away, context),
    people: () => byPerson(away.spans, context),
  };
}
