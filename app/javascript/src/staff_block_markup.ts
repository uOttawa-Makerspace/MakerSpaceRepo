// The blocks of the staff view and their words, and the marks of what lies
// outside the hours drawn.
import { EventImpl } from "@fullcalendar/core/internal";
import { Tooltip } from "bootstrap";

import { rowTimes } from "./away_words.js";
import { eventClick } from "./calendar_helper.js";
import { element } from "./element.js";
import { paint, sentence, wordsOf } from "./event_look.js";
import type { Block, Outside } from "./staff_blocks.js";
import type { Member, Page, StaffEntry } from "./staff_entries.js";
import { DAY_MS, fieldValue, startOfDay } from "./wall_time.js";

// The times written in one drawing: the same hours repeat, and each writing
// builds a formatter.
let written = new Map<string, string>();

export const newDrawing = () => (written = new Map());

function kept(of: unknown[], write: () => string) {
  const key = JSON.stringify(of);
  if (!written.has(key)) written.set(key, write());
  return written.get(key)!;
}

export const formatted = (page: Page, wall: number, format: object) =>
  kept([wall, format], () =>
    page.calendar.formatDate(fieldValue(wall), format),
  );

export const warning = (extra: string) =>
  element("i", {
    class: `fa-solid fa-triangle-exclamation ${extra}`,
    "aria-hidden": "true",
  });

const HOURS_OF_EVENT = {
  hour: "numeric",
  minute: "2-digit",
  meridiem: false,
};

// The times of an entry, an end it does not have left out.
const timesOf = (page: Page, { start, end, slice }: StaffEntry) =>
  rowTimes(
    { start, end, hasEnd: slice.def.hasEnd },
    {
      words: page.texts.away,
      format: (wall: number, format: object) => formatted(page, wall, format),
    },
  );

// An event's hours as the week view writes them. One of a day or more says its
// days, or that it is all day.
function eventTime(page: Page, entry: StaffEntry) {
  const { start, end, slice } = entry;
  const { allDay, hasEnd } = slice.def;
  const overDays = startOfDay(end - 1) !== startOfDay(start);
  if (overDays || (!allDay && end - start >= DAY_MS)) {
    return timesOf(page, entry);
  }
  if (allDay) return "";
  if (!hasEnd) return formatted(page, start, HOURS_OF_EVENT);
  return kept([start, end], () =>
    page.calendar.formatRange(
      fieldValue(start),
      fieldValue(end),
      HOURS_OF_EVENT,
    ),
  );
}

// An event's title, time and whole names.
function eventWords(page: Page, entry: StaffEntry) {
  const { title, extendedProps } = entry.slice.def;
  return wordsOf(
    {
      event: { title, extendedProps },
      timeText: eventTime(page, entry),
    },
    page.texts.nobodyAssigned,
  );
}

// What an entry says, in its tooltip and to a screen reader, and an event's
// title. The tooltip adds the description itself; an absence's name has it too.
function textsOf(page: Page, { entry, away, elsewhere }: Marked) {
  const { title, description, draft } = entry.slice.def.extendedProps;
  const words = page.texts.staffView;
  if (entry.kind === "elsewhere") {
    const there = entry.slice.def.extendedProps.elsewhere;
    const time = eventTime(page, entry);
    const text = sentence(there.space, time, there.draft && words.draft);
    return { text, name: text, title: "" };
  }
  if (entry.kind === "away") {
    const text = sentence(words.away, timesOf(page, entry), title);
    return { text, name: sentence(text, description), title: "" };
  }
  const event = eventWords(page, entry);
  const text = sentence(
    event.title,
    event.time,
    event.names,
    draft && words.draft,
    away && words.awayThen,
    elsewhere && words.elsewhereThen,
  );
  return { text, name: text, title: event.title };
}

// Opens what the week view opens: the event as FullCalendar builds it from what
// is drawn. The calendar's own list can already hold newer ones.
function press(page: Page, { slice }: StaffEntry) {
  const calendar = page.calendar as unknown as {
    getCurrentData(): ConstructorParameters<typeof EventImpl>[0];
  };
  eventClick(
    new EventImpl(calendar.getCurrentData(), slice.def, slice.instance!),
  );
}

type Marked = Pick<Block<StaffEntry>, "entry" | "away" | "elsewhere">;

// What a button is drawn as, by its kind. A draft of this space is named, which
// offScreen (the drafts menus) looks for; a shift elsewhere is another space's
// to publish.
function dress(el: HTMLElement, { kind, slice }: StaffEntry) {
  const { def } = slice;
  const { draft, elsewhere } = def.extendedProps;
  if (kind === "away") el.dataset.away = "";
  if (kind === "elsewhere") {
    el.dataset.elsewhere = "";
    if (elsewhere.draft) el.dataset.draft = "";
  }
  if (kind !== "event") return;
  el.dataset.muted = draft ? "draft" : "event";
  if (draft) el.dataset.eventId = def.publicId;
}

// Whether a press opens a dialog: an event's, or a stored absence's. One of a
// linked calendar has none, nor has a shift in another space.
const opens = ({ kind, slice }: StaffEntry) =>
  kind === "event" || Boolean(slice.def.extendedProps.eventType);

// An event's name says who is on it. An absence's and a shift's in another space
// say whose row they are in: a button reached by itself is read without it.
const whose = ({ kind }: StaffEntry, member?: Member) =>
  kind === "event" ? "" : member!.name;

// A button for an entry, saying what it is; `title` is an event's.
function entryButton(
  page: Page,
  marked: Marked,
  className: string,
  key: string,
  member?: Member,
) {
  const { entry } = marked;
  const { description } = entry.slice.def.extendedProps;
  const el = element("button", { type: "button", class: className });
  el.dataset.key = key;
  dress(el, entry);
  if (opens(entry))
    el.addEventListener("click", () => {
      // a finger never leaves a button, so its tooltip would stay over the
      // dialog; Bootstrap shows it from a timer, which may not have run yet
      setTimeout(() => Tooltip.getInstance(el)?.hide());
      press(page, entry);
    });
  else el.setAttribute("aria-disabled", "true");
  if (marked.away || marked.elsewhere) el.dataset.clash = "";
  const { text, name, title } = textsOf(page, marked);
  el.setAttribute("aria-label", sentence(name, whose(entry, member)));
  page.addTooltip({ el, event: { extendedProps: { description } } }, text);
  return { el, title };
}

// Where a button stands among those that share the height.
function share(el: HTMLElement, lane: number, lanes: number) {
  el.style.setProperty("--lane", String(lane));
  el.style.setProperty("--lanes", String(lanes));
}

// The others on an event, each person once: not a deleted account, nor the one
// of the row.
function othersOn({ people }: StaffEntry, member: Member) {
  return new Set(people.filter((id) => id && id !== member.id)).size;
}

// One line where the row is shared; else three, the last kept for "+1" or for
// the warning sign.
function titleLines(lanes: number, taken: number) {
  if (lanes > 1) return 1;
  return taken ? 2 : 3;
}

// The title, as many lines of it as the block has room for, and how many
// others are on the event. In somebody's row the block has that person's
// colour; the other rows, and somebody without a colour, keep the grey of the
// stylesheet.
function writeEvent(
  block: Block<StaffEntry>,
  el: HTMLElement,
  title: string,
  member?: Member,
) {
  const others = member ? othersOn(block.entry, member) : 0;
  const warned = el.hasAttribute("data-clash");
  el.style.setProperty(
    "--title-lines",
    String(titleLines(block.lanes, others + Number(warned))),
  );
  el.append(element("span", { class: "staff-title" }, title));
  if (others) {
    const more = { class: "staff-more", "aria-hidden": "true" };
    el.append(element("span", more, `+${others}`));
  }
  if (warned) el.append(warning("staff-clash"));
  const { draft } = block.entry.slice.def.extendedProps;
  paint({
    el,
    event: {
      backgroundColor: member?.color ?? "",
      extendedProps: { draft },
    },
  });
}

// A shift in another space: its name on a plain block.
function writeElsewhere(block: Block<StaffEntry>, el: HTMLElement) {
  const { space } = block.entry.slice.def.extendedProps.elsewhere;
  el.style.setProperty("--title-lines", String(titleLines(block.lanes, 0)));
  el.append(element("span", { class: "staff-title" }, space));
}

export function blockElement(
  page: Page,
  block: Block<StaffEntry>,
  key: string,
  member?: Member,
) {
  const { el, title } = entryButton(page, block, "staff-block", key, member);
  el.style.setProperty("--from", String(block.left));
  el.style.setProperty("--to", String(block.right));
  share(el, block.lane, block.lanes);
  if (block.entry.kind === "event") writeEvent(block, el, title, member);
  if (block.lanes > 1) el.dataset.shared = "";
  if (block.entry.kind === "elsewhere") writeElsewhere(block, el);
  return el;
}

// A small mark at the edge of a day, for what lies beyond its hours. Those of
// one edge share the height.
export function markElement(
  page: Page,
  mark: Outside<StaffEntry>,
  place: { lane: number; lanes: number },
  key: string,
  member?: Member,
) {
  const { el } = entryButton(page, mark, "staff-out", key, member);
  el.dataset.edge = mark.edge;
  share(el, place.lane, place.lanes);
  const side = mark.edge === "before" ? "left" : "right";
  el.append(
    element("i", {
      class: `fa-solid fa-chevron-${side}`,
      "aria-hidden": "true",
    }),
  );
  return el;
}
