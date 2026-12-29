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

// What view= calls each view of a calendar page.
const VIEW_NAMES: Record<string, string> = {
  timeGridWeek: "week",
  dayGridMonth: "month",
};

// The view view= names, if any.
const addressView = (params: URLSearchParams) =>
  Object.keys(VIEW_NAMES).find(
    (type) => VIEW_NAMES[type] === params.get("view"),
  );

// The address names the calendar's date (date=2026-12-14) only while the week
// or month shown does not hold today, so a page left on the current one moves
// on with the time, and its view (view=month) only while that is not the usual
// one. The calendar's dates read as Toronto wall time.
function keepPlace(
  { type, calendar, currentStart, currentEnd }: ViewApi,
  usualView: string | undefined,
) {
  const now = today();
  const current = dateValue(currentStart) <= now && now < dateValue(currentEnd);
  const view = type === usualView ? undefined : VIEW_NAMES[type];
  replaceAddress((params) => {
    if (current) params.delete("date");
    else params.set("date", dateValue(calendar.getDate()));
    if (view) params.set("view", view);
    else params.delete("view");
  });
}

// The options of a calendar that opens in the view and on the date its address
// names, or else in its usual view and on today in Toronto, and keeps the
// address up to date.
export function keptInAddress(options: CalendarOptions): CalendarOptions {
  const params = new URLSearchParams(window.location.search);
  return {
    ...options,
    initialView: addressView(params) ?? options.initialView,
    initialDate: addressDay(params) ?? today(),
    // the page's own work first: the browser may refuse the address change
    datesSet: (info) => {
      options.datesSet?.(info);
      keepPlace(info.view, options.initialView);
    },
  };
}
