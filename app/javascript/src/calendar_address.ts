// What a calendar page shows is kept in its address, so a reload, a shared
// link and a redirect back to the page show it again.
import { Turbo } from "@hotwired/turbo-rails";
import type { CalendarOptions, ViewApi } from "@fullcalendar/core";
import { dateValue, instantToWall } from "./wall_time.js";

// The day a parameter names (start=2026-03-02) as Date reads it, which also
// takes other forms and carries 31 February into March; undefined when Date
// reads none.
export function namedDay(params: URLSearchParams, name: string) {
  const day = new Date(params.get(name) ?? NaN);
  return isNaN(day.getTime()) ? undefined : day;
}

// Changes the address in place: no new step in the history. It goes through
// Turbo, which compares a form's redirect with the address it knows and would
// otherwise add a second step for the same page.
export function replaceAddress(change: (params: URLSearchParams) => void) {
  const url = new URL(window.location.href);
  change(url.searchParams);
  const { history, restorationIdentifier } = Turbo.navigator;
  history.replace(url, restorationIdentifier);
}

// Today in Toronto, as "2026-12-14". FullCalendar would read a Date of now as
// UTC, which is already tomorrow late in the evening.
export const today = () => dateValue(instantToWall(Date.now()));

// The day in date=, which counts only when it is a real day written
// YYYY-MM-DD: the day read back is then the text.
function addressDay(params: URLSearchParams) {
  const day = namedDay(params, "date");
  return day && dateValue(day) === params.get("date") ? day : undefined;
}

// The two views of a phone (phone_calendar.ts).
export const PHONE_DAY = "timeGridDay";
export const PHONE_LIST = "listWeek";

// The views of a calendar page: what view= calls each, the width that offers it
// and the view that stands for it on the other width.
const VIEWS: Record<
  string,
  { name: string; on: "phone" | "wide"; other?: string }
> = {
  timeGridWeek: { name: "week", on: "wide", other: PHONE_DAY },
  dayGridMonth: { name: "month", on: "wide", other: PHONE_DAY },
  staffWeek: { name: "staff", on: "wide", other: "staffDay" },
  staffDay: { name: "staffday", on: "phone", other: "staffWeek" },
  [PHONE_DAY]: { name: "day", on: "phone", other: "timeGridWeek" },
  [PHONE_LIST]: { name: "list", on: "phone", other: "timeGridWeek" },
};

// Every calendar has these; any other view only where its options name it.
const EVERYWHERE = ["timeGridWeek", "dayGridMonth"];

const isPhoneView = (type: string) => VIEWS[type]?.on === "phone";

// The view view= names, if any.
const addressView = (params: URLSearchParams) =>
  Object.keys(VIEWS).find((type) => VIEWS[type].name === params.get("view"));

// A view, or the one that stands for it on this width, if the calendar has it.
function viewFor(type: string, width: "phone" | "wide", views: object) {
  const view = VIEWS[type];
  const match = view?.on === width ? type : view?.other;
  if (match && (EVERYWHERE.includes(match) || match in views)) return match;
}

// The view to open in: the one the address names, or else the usual one, as
// this width shows it. views are those of the calendar's options.
export function openingView(
  phone: boolean,
  usualView: string | undefined,
  views: object = {},
) {
  const view = addressView(new URLSearchParams(window.location.search));
  const width = phone ? "phone" : "wide";
  const named = view && viewFor(view, width, views);
  if (named) return named;
  return phone ? usualOnPhone(usualView, views) : usualView;
}

// The view of a phone that stands for the usual one.
function usualOnPhone(usualView: string | undefined, views: object) {
  return viewFor(usualView ?? "", "phone", views) ?? PHONE_DAY;
}

// The day in date=, as written, if it names one.
export function addressDate() {
  const day = addressDay(new URLSearchParams(window.location.search));
  return day && dateValue(day);
}

// The address names the calendar's date (date=2026-12-14) only while the day,
// week or month shown does not hold today (on a phone: is not today), so a
// page left on the current one moves on with the time, and its view
// (view=month) only while that is not the usual one. The calendar's dates read
// as Toronto wall time.
export function keepPlace(
  { type, calendar, currentStart, currentEnd }: ViewApi,
  usualView: string | undefined,
) {
  const now = today();
  const current = isPhoneView(type)
    ? dateValue(calendar.getDate()) === now
    : dateValue(currentStart) <= now && now < dateValue(currentEnd);
  const view = type === usualView ? undefined : VIEWS[type]?.name;
  replaceAddress((params) => {
    if (current) params.delete("date");
    else params.set("date", dateValue(calendar.getDate()));
    if (view) params.set("view", view);
    else params.delete("view");
  });
}

// The options of a calendar that opens in the view and on the date its address
// names, or else in its usual view and on today in Toronto, and keeps the
// address up to date. A phone's views write nothing by themselves: the address
// changes when something is chosen there (phone_calendar.ts), so that one
// opened at a week or month keeps it for a wider window. Nothing is written
// while `turning` says the window is crossing the border of a phone either.
export function keptInAddress(
  options: CalendarOptions,
  phone = false,
  turning?: () => boolean,
): CalendarOptions {
  const params = new URLSearchParams(window.location.search);
  return {
    ...options,
    initialView: openingView(phone, options.initialView, options.views),
    initialDate: addressDay(params) ?? today(),
    // the page's own work first: the browser may refuse the address change
    datesSet: (info) => {
      options.datesSet?.(info);
      if (!isPhoneView(info.view.type) && !turning?.())
        keepPlace(info.view, options.initialView);
    },
  };
}
