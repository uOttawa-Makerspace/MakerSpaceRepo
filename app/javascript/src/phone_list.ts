// The rows of the list of a phone (phone_calendar.ts): what the page says of
// each event, its colour as an edge, and who is away while it runs.
import type {
  CalendarOptions,
  EventApi,
  EventMountArg,
} from "@fullcalendar/core";
import { element } from "./element.js";
import { coloursOf } from "./event_look.js";

// What a row says (listEntry of the page's controller).
export interface ListEntry {
  title: string;
  detail?: string;
  // how many are away on that day while it runs, in words
  away?: string;
  opens?: boolean;
}

export interface ListedPage {
  listEntry(event: EventApi, day?: string): ListEntry;
  markDrawn?(info: EventMountArg): void;
}

export class PhoneList {
  declare readonly page: ListedPage;
  // the rows now drawn
  declare rows: Map<HTMLElement, EventApi>;

  constructor(page: ListedPage) {
    this.page = page;
    this.rows = new Map();
  }

  options(): CalendarOptions {
    return {
      listDayFormat: { weekday: "short", month: "short", day: "numeric" },
      listDaySideFormat: false,
      eventContent: (info) => ({ domNodes: [this.rowNode(info.event)] }),
      eventDidMount: (info) => this.mountRow(info),
      eventWillUnmount: (info) => {
        this.rows.delete(info.el);
      },
    };
  }

  rowNode(event: EventApi) {
    const { title, detail, opens } = this.page.listEntry(event);
    const lines = [element("span", { class: "phone-row-title" }, title)];
    if (detail)
      lines.push(element("span", { class: "phone-row-detail" }, detail));
    // the words are what a key presses; the whole row takes a finger
    const words = opens
      ? element("button", { type: "button", class: "phone-row-words" })
      : element("span", { class: "phone-row-words" });
    words.append(...lines);
    return element("div", { class: "phone-row" }, words);
  }

  // The row's colour edge, its count, and a place for the focus to return to.
  mountRow(info: EventMountArg) {
    const { el, event } = info;
    this.rows.set(el, event);
    el.tabIndex = -1;
    const [colour] = coloursOf(event);
    if (colour)
      el.querySelector<HTMLElement>(".fc-list-event-dot")!.style.borderColor =
        colour;
    this.writeAway(el, event);
    this.page.markDrawn?.(info);
  }

  // The count of each row, when what it is made from has changed.
  countAgain() {
    this.rows.forEach((event, row) => this.writeAway(row, event));
  }

  // Nobody away leaves no element, and no room kept for one.
  writeAway(row: HTMLElement, event: EventApi) {
    const cell = row.querySelector(".phone-row");
    if (!cell) return;
    cell.querySelector(".phone-row-away")?.remove();
    const { away } = this.page.listEntry(event, dayOf(row));
    if (away) cell.append(element("span", { class: "phone-row-away" }, away));
  }
}

// The day a row is listed under: an event over several days has a row in each.
function dayOf(row: Element) {
  let before: Element | null = row;
  while (before && !before.classList.contains("fc-list-day"))
    before = before.previousElementSibling;
  return (before as HTMLElement | null)?.dataset.date;
}
