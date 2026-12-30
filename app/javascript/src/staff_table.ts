// The table of the staff view: its header, one row for each person with their
// blocks, and the legend that says what the drawing means.
import { sliceEvents } from "@fullcalendar/core";

import { today } from "./calendar_address.js";
import { element } from "./element.js";
import {
  blockElement,
  formatted,
  markElement,
  newDrawing,
  warning,
} from "./staff_block_markup.js";
import { axisOf, outsideOf, placeDay, staffRows } from "./staff_blocks.js";
import type { Axis, Row } from "./staff_blocks.js";
import {
  daysShown,
  entriesOf,
  hasUnreadableRepeat,
  staffOf,
} from "./staff_entries.js";
import type { Page, StaffEntry, ViewProps } from "./staff_entries.js";
import { HOUR_MS, dateValue, sinceMidnight } from "./wall_time.js";

// the hours of the lines of a day, and of their labels
const HOUR_LINE_MS = 2 * HOUR_MS;

// The hour as the page's language numbers it (1 to 12, or 0 to 23).
function hourLabel(page: Page, hour: number) {
  const part = new Intl.DateTimeFormat(page.language, {
    hour: "numeric",
    timeZone: "UTC",
  })
    .formatToParts(hour * HOUR_MS)
    .find(({ type }) => type === "hour")!;
  return Number(part.value).toLocaleString(page.language);
}

// A day's header: its name, and every second hour once. A label with only one
// hour left of the day would stick out of it.
function dayHeader(page: Page, day: number, axis: Axis) {
  const format = {
    weekday: "short",
    month: "numeric",
    day: "numeric",
    omitCommas: true,
  };
  const hours: HTMLElement[] = [];
  for (let at = axis.from; at + HOUR_MS < axis.to; at += HOUR_LINE_MS) {
    const label = element("span", {}, hourLabel(page, at / HOUR_MS));
    label.style.setProperty(
      "--from",
      String((at - axis.from) / (axis.to - axis.from)),
    );
    hours.push(label);
  }
  const th = element(
    "th",
    {
      scope: "col",
      role: "columnheader",
      class: "staff-day",
      "data-date": dateValue(day),
    },
    element("span", {}, formatted(page, day, format)),
    element("span", { class: "staff-hours", "aria-hidden": "true" }, ...hours),
  );
  if (dateValue(day) === today()) th.setAttribute("aria-current", "date");
  return th;
}

// A warning beside a name, whose words say that their row may miss absences.
const rowSign = (words: string) =>
  element(
    "span",
    { class: "text-warning-emphasis", title: words },
    warning(""),
    element("span", { class: "visually-hidden" }, words),
  );

// The sidebar's sign of a linked calendar that cannot be read, and one for a
// repeat that cannot be.
function unreadableSigns(page: Page, id: number) {
  const linked = page.unreadableStaffTargets.find(
    (each) => each.dataset.id === String(id) && !each.hidden,
  );
  return [
    linked?.getAttribute("aria-label"),
    hasUnreadableRepeat(page, id) && page.texts.staffView.unreadableRepeat,
  ]
    .filter((words) => typeof words === "string")
    .map(rowSign);
}

// What the sidebar's filters hide of this person.
function hiddenOf(page: Page, id: string) {
  const unticked = (boxes: HTMLInputElement[]) =>
    boxes.some((box) => box.value === id && !box.checked);
  const words = page.texts.staffView;
  const events =
    unticked(page.staffEventsTargets) ||
    page.eventTypeTargets.some((box) => !box.checked);
  return [
    unticked(page.staffTargets) && words.absencesHidden,
    events && words.eventsHidden,
  ].filter((each) => typeof each === "string");
}

const memberOf = (page: Page, id: Row["id"]) =>
  page.staffValue.find((each) => each.id === id);

// Free for how long: with weekends hidden, nothing is known of them.
function freeWords(page: Page, days: number) {
  const words = page.texts.staffView;
  if (days === 1) return words.freeDay;
  return page.calendar.getOption("weekends")
    ? words.freeWeek
    : words.freeWeekdays;
}

// A person's colour, name, what is hidden of them, hours (the sidebar's) and,
// with nothing in a row that hides nothing, that they are free; showFree
// (staff_view.ts) shows that once it is known.
function personHeader(
  page: Page,
  row: Row<StaffEntry> & { id: number },
  days: number,
  hoursOf: (id: string) => string,
) {
  const member = memberOf(page, row.id)!;
  const id = String(row.id);
  const swatch = element("span", { class: "staff-swatch" });
  if (member.color) swatch.style.backgroundColor = member.color;
  const signs = unreadableSigns(page, row.id);
  const hidden = hiddenOf(page, id);
  const isFree =
    !signs.length && !hidden.length && row.days.every((parts) => !parts.length);
  const free = isFree
    ? element(
        "span",
        { class: "visually-hidden", "data-free": "" },
        freeWords(page, days),
      )
    : null;
  return [
    swatch,
    element(
      "span",
      { class: "staff-who" },
      element("span", { class: "staff-name" }, member.name),
      ...hidden.map((note) => element("span", { class: "staff-hidden" }, note)),
    ),
    ...signs,
    element("span", { class: "staff-total" }, hoursOf(id)),
    free,
  ].filter((node) => node !== null);
}

function rowHeader(
  page: Page,
  row: Row<StaffEntry>,
  days: number,
  hoursOf: (id: string) => string,
) {
  const { id } = row;
  const content =
    typeof id === "number"
      ? personHeader(page, { ...row, id }, days, hoursOf)
      : [element("span", { class: "staff-name" }, page.texts.staffView[id])];
  return element(
    "th",
    { scope: "row", role: "rowheader" },
    element("div", { class: "staff-person" }, ...content),
  );
}

// Its marks before the day's hours, its blocks, then the marks after them. A
// button is known by its event, so that the keyboard stays on it.
function dayCell(page: Page, row: Row<StaffEntry>, i: number, axis: Axis) {
  const member = memberOf(page, row.id);
  const key = ({ slice, start }: StaffEntry) =>
    `${row.id}/${i}/${slice.def.publicId || start}`;
  const outside = outsideOf(row.days[i], axis, row.others);
  const marks = (edge: "before" | "after") => {
    const there = outside.filter((mark) => mark.edge === edge);
    return there.map((mark, lane) =>
      markElement(
        page,
        mark,
        { lane, lanes: there.length },
        `${key(mark.entry)}/${edge}`,
        member,
      ),
    );
  };
  const placed = placeDay(row.days[i], axis, row.others);
  const blocks = placed.map((block) =>
    blockElement(page, block, key(block.entry), member),
  );
  const before = marks("before");
  const after = marks("after");
  const track = element(
    "div",
    { class: "staff-track" },
    ...before,
    ...blocks,
    ...after,
  );
  markShared(
    track,
    Math.max(before.length, after.length, ...placed.map(({ lanes }) => lanes)),
  );
  return element("td", { role: "cell" }, track);
}

// How many things share a row's height at most: a phone gives each room for a
// finger (calendar_staff_view.scss).
function markShared(track: HTMLElement, most: number) {
  if (most < 2) return;
  track.dataset.shared = "";
  track.style.setProperty("--most", String(most));
}

// A day with a mark at an edge keeps that edge free of the hours, in its header
// and in every row: no mark lies on a block, and the hours stay in line.
function keepEdgesFree(table: HTMLElement) {
  const rows = [...table.querySelectorAll("tr")];
  table.querySelectorAll<HTMLElement>(".staff-out").forEach((mark) => {
    const column = mark.closest("td")!.cellIndex;
    rows.forEach((row) =>
      row.children[column].setAttribute(`data-mark-${mark.dataset.edge}`, ""),
    );
  });
}

// What the drawing means; showFree writes what an empty place means, and hides
// the line about the weekend while it is not known. A shift elsewhere and a
// warning are explained only when one is drawn.
export function legend(page: Page, drawn: HTMLElement, emptyWeekend: boolean) {
  const words = page.texts.staffView;
  const key = (kind: string, ...content: (Node | string)[]) =>
    element("span", { class: "staff-key", "data-key-of": kind }, ...content);
  const swatch = () =>
    element("span", { class: "staff-sample", "aria-hidden": "true" });
  const has = (mark: string) => Boolean(drawn.querySelector(`[${mark}]`));
  const saysWeekend =
    emptyWeekend && Boolean(page.calendar.getOption("weekends"));
  return element(
    "div",
    { class: "staff-legend" },
    key("away", swatch(), words.away),
    key("assigned", swatch(), words.assigned),
    ...(has("data-elsewhere")
      ? [key("elsewhere", swatch(), words.elsewhere)]
      : []),
    key("free", words.emptyFree),
    ...(has("data-clash") ? [key("warning", warning(""), words.clashKey)] : []),
    ...(saysWeekend ? [key("weekend", words.emptyWeekend)] : []),
  );
}

// The times of day of the calendar's options, which the week view keeps to.
const limitsOf = ({ calendar }: Page) => ({
  from: sinceMidnight(calendar.getOption("slotMinTime") as string),
  to: sinceMidnight(calendar.getOption("slotMaxTime") as string),
});

export function table(page: Page, props: ViewProps, emptyWeekend: boolean) {
  newDrawing();
  const days = daysShown(page, props, emptyWeekend);
  const { entries, known } = entriesOf(props, sliceEvents(props));
  const rows = staffRows(entries, days, staffOf(page), known);
  const axis = axisOf(rows, limitsOf(page));
  const hoursOf = page.staffHours();
  const corner = element(
    "th",
    { scope: "col", role: "columnheader", class: "staff-corner" },
    element("span", { class: "visually-hidden" }, page.texts.staffView.column),
  );
  const head = days.map((day) => dayHeader(page, day, axis));
  const body = rows.map((row) =>
    element(
      "tr",
      { role: "row" },
      rowHeader(page, row, days.length, hoursOf),
      ...days.map((_, i) => dayCell(page, row, i, axis)),
    ),
  );
  const drawn = element(
    "table",
    { class: "staff-table", role: "table" },
    element(
      "thead",
      { role: "rowgroup" },
      element("tr", { role: "row" }, corner, ...head),
    ),
    element("tbody", { role: "rowgroup" }, ...body),
  );
  keepEdgesFree(drawn);
  drawn.style.setProperty("--days", String(days.length));
  // a line every two hours, as a share of the day
  drawn.style.setProperty(
    "--step",
    String(HOUR_LINE_MS / (axis.to - axis.from)),
  );
  return drawn;
}
