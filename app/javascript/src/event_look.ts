// How the new look draws an event in the week view of any calendar page (and
// in the staff view of the admin calendar): a muted fill in its staff colours
// (stripes for several people), a strong edge in the first one, and its title,
// time and first names, each on one line. The share of the colour in the fill
// is a token, small enough for the text to read on any colour.
import type {
  EventApi,
  EventContentArg,
  EventMountArg,
} from "@fullcalendar/core";
import { isHexColour } from "./calendar_background.js";
import { element } from "./element.js";

// Who is on an event, as the server sends it. A deleted account has neither
// id nor name.
interface Assigned {
  id: number | null;
  name: string | null;
}

// What an event's look is made from: the calendar's own event, or what the
// staff view holds of one.
type Looked = Pick<EventApi, "backgroundColor" | "extendedProps">;

// What the words of an event are made from.
interface Drawn {
  event: Pick<EventApi, "title" | "extendedProps">;
  timeText: string;
}

// The admin-calendar controller, by what is used of it here.
interface Page {
  texts: { nobodyAssigned: string };
  decorate(info: EventMountArg): void;
  addTooltip(info: EventMountArg, text: string): void;
}

// The staff colours of the server's background (each stripe names its colour
// twice), else the colour of an imported calendar.
export function coloursOf({ backgroundColor, extendedProps }: Looked) {
  const named = extendedProps.background?.match(/#[0-9a-f]+/gi);
  if (named) return named.filter((_: string, i: number) => i % 2 === 0);
  return isHexColour(backgroundColor) ? [backgroundColor] : [];
}

const muted = (colour: string) =>
  `color-mix(in srgb, ${colour} var(--mr-color-event-share), var(--mr-color-surface))`;

// Equal stripes, one for each colour.
function fillOf(colours: string[]) {
  const width = 100 / colours.length;
  const stops = colours.map(
    (colour, i) => `${muted(colour)} ${width * i}% ${width * (i + 1)}%`,
  );
  return `linear-gradient(to right, ${stops.join(", ")})`;
}

// An event with no colour of its own keeps the calendar's. A draft is marked,
// for an outline that does not rest on colour.
export function paint({ el, event }: { el: HTMLElement; event: Looked }) {
  const colours = coloursOf(event);
  if (!colours.length) return;
  el.style.background = fillOf(colours);
  el.style.borderColor = colours[0];
  el.dataset.muted = event.extendedProps.draft ? "draft" : "event";
}

const firstName = (name: string | null) => name?.split(" ")[0];

// An event says who is on it on a line of its own, so its title leaves them
// out. `nobody` is the page's word for an event without anybody (the server
// sends one with the id 0 for it), `written` how a name is written.
export function wordsOf(
  { event, timeText }: Drawn,
  nobody: string,
  written: (name: string | null) => string | null | undefined = (name) => name,
) {
  const { titleAlone, assignedUsers } = event.extendedProps;
  return {
    title: titleAlone ?? event.title,
    time: timeText,
    names: assignedUsers
      ?.map(({ id, name }: Assigned) => (id === 0 ? nobody : written(name)))
      .filter(Boolean) // a deleted account has no name
      .join(", "),
  };
}

// The parts of a sentence that says what something is, those without words left
// out.
export const sentence = (...parts: unknown[]) =>
  parts.filter(Boolean).join(" · ");

// The lines of an event, those it has no words for left out.
function eventLines(info: Drawn, nobody: string) {
  const { title, time, names } = wordsOf(info, nobody, firstName);
  const line = (className: string, text: string | undefined) =>
    text ? [element("div", { class: className }, text)] : [];
  return {
    domNodes: [
      ...line("fc-event-title", title),
      ...line("fc-event-time", time),
      ...line("event-people", names),
    ],
  };
}

// The options of the week view that draw its events so. `page` is the page's
// controller, which draws the outline of a time being chosen. The tooltip has
// what the lines may have cut, with whole names.
export const mutedWeek = (page: Page) => ({
  eventContent: (info: EventContentArg) =>
    info.isMirror || eventLines(info, page.texts.nobodyAssigned),
  eventDidMount(info: EventMountArg) {
    if (info.isMirror) return page.decorate(info);
    paint(info);
    const { title, time, names } = wordsOf(info, page.texts.nobodyAssigned);
    page.addTooltip(info, sentence(title, time, names));
  },
});
