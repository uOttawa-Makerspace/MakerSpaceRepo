// The staff view of the admin calendar's new look: one row for each person, the
// days from left to right. It is a custom view of FullCalendar, so the
// toolbar, the range, the feeds and the filters are the calendar's own; only
// the drawing is here (staff_table.ts). staffWeek shows the days of the week
// view, staffDay one day.
import { createPlugin } from "@fullcalendar/core";
import { Tooltip } from "bootstrap";

import { makeCalendarAccessible } from "./calendar_accessibility.js";
import { element } from "./element.js";
import { allAsked, FEEDS, isEmptyWeekend } from "./staff_entries.js";
import type { Page, ViewProps } from "./staff_entries.js";
import { legend, table } from "./staff_table.js";

// Under this width not three letters of a title fit: the colour only, the rest
// being in the name and the tooltip. From WIDE_PX on, "+1" has room too.
const BARE_PX = 28;
const WIDE_PX = 48;
// Hour labels closer than this run into each other: every second one stays.
const LABEL_PX = 22;

// Every width is read before anything is written: the table is laid out once.
function fit(root: HTMLElement) {
  const blocks = [...root.querySelectorAll<HTMLElement>(".staff-block")];
  const widths = blocks.map((block) => block.offsetWidth);
  blocks.forEach((block, i) => {
    block.toggleAttribute("data-bare", widths[i] < BARE_PX);
    block.toggleAttribute("data-wide", widths[i] >= WIDE_PX);
  });
  // a table wider than its box scrolls sideways there, the names staying
  const drawn = root.querySelector<HTMLElement>(".staff-table")!;
  // the narrowest day's: one with a mark at an edge has less room
  const days = [...root.querySelectorAll<HTMLElement>(".staff-hours")];
  const apart =
    Math.min(...days.map((hours) => hours.offsetWidth)) *
    Number(drawn.style.getPropertyValue("--step"));
  root.toggleAttribute("data-scrolls", drawn.offsetWidth > root.clientWidth);
  root.toggleAttribute("data-few-hours", apart < LABEL_PX);
}

const dispose = (root: HTMLElement) =>
  root
    .querySelectorAll(".staff-block, .staff-out")
    .forEach((button) => Tooltip.getInstance(button)?.dispose());

const isFailed = (page: Page) =>
  FEEDS.some((feed) => page.failedFeeds.get(feed)?.length);

// Draws the table again in `root`, keeping the keyboard on the button it was on.
function redraw(
  page: Page,
  root: HTMLElement,
  props: ViewProps,
  emptyWeekend: boolean,
) {
  const focused = root.contains(document.activeElement)
    ? (document.activeElement as HTMLElement).dataset.key
    : undefined;
  dispose(root);
  const drawn = table(page, props, emptyWeekend);
  root.replaceChildren(legend(page, drawn, emptyWeekend), drawn);
  const { start, end } = props.dateProfile.activeRange!;
  root.dataset.range = `${start.valueOf()}/${end.valueOf()}`;
  if (!focused) return;
  // by comparing: an imported calendar picks its own ids
  [...root.querySelectorAll<HTMLElement>("[data-key]")]
    .find((button) => button.dataset.key === focused)
    ?.focus();
}

// What an empty place means, by what is known of it.
function emptyMeans(page: Page, failed: boolean) {
  const words = page.texts.staffView;
  if (page.loading) return words.loading;
  if (failed) return words.incomplete;
  const hidden = page.eventTypeTargets.some((box) => !box.checked);
  return hidden ? words.emptyHidden : words.emptyFree;
}

// Says "free", and that the weekend is empty, only where nothing is still on
// its way or missing.
function showFree(page: Page, root: HTMLElement) {
  const failed = isFailed(page);
  root
    .querySelectorAll<HTMLElement>('[data-free], [data-key-of="weekend"]')
    .forEach((said) => (said.hidden = page.loading || failed));
  root
    .querySelectorAll('[data-key-of="free"]')
    .forEach((key) => (key.textContent = emptyMeans(page, failed)));
}

// While a feed loads, FullCalendar draws the rows it had: those of another
// range are not shown as this one's. `held` is the range last drawn complete:
// no feed had failed, and each had been asked for all of its days.
function showStale(
  page: Page,
  root: HTMLElement,
  drawn?: { start: Date; end: Date },
  held?: string,
) {
  const { range } = root.dataset;
  root.toggleAttribute("data-stale", page.loading && range !== held);
  if (page.loading) return held;
  return drawn && !isFailed(page) && allAsked(page, drawn) ? range : undefined;
}

// `page` is the admin-calendar controller. The plugin holds the two views;
// `settled` is to be called when a feed has answered or failed.
export function staffView(page: Page) {
  const root = element("div", { class: "staff-view" });
  const sizes = new ResizeObserver(() => fit(root));
  let held: string | undefined;
  let drawn: { start: Date; end: Date } | undefined;
  let emptyWeekend = false;
  const settled = () => {
    showFree(page, root);
    held = showStale(page, root, drawn, held);
  };
  const view = {
    content(props: ViewProps) {
      // decided once every feed has answered, and kept while one is on its
      // way, so that the days do not move twice
      if (!page.loading) {
        emptyWeekend =
          !isFailed(page) &&
          isEmptyWeekend(page, props.dateProfile.activeRange!);
      }
      redraw(page, root, props, emptyWeekend);
      drawn = props.dateProfile.activeRange!;
      settled();
      sizes.observe(root);
      // the table is on the page only after FullCalendar has put it there
      queueMicrotask(() => fit(root));
      return { domNodes: [root] };
    },
    // the calendar's own viewDidMount does not run for a view made so
    didMount: () => makeCalendarAccessible(page.calendarTarget),
    // An option that is set mounts the view anew before the old one is dropped,
    // with the same root: only a root that has left the page is let go.
    willUnmount() {
      queueMicrotask(() => {
        if (root.isConnected) return;
        sizes.disconnect();
        dispose(root);
        // another view draws other rows: none of these is current on return
        held = undefined;
        emptyWeekend = false;
        delete root.dataset.range;
      });
    },
  };
  return {
    plugin: createPlugin({
      name: "staffView",
      views: {
        staffWeek: { ...view, duration: { weeks: 1 } },
        staffDay: { ...view, duration: { days: 1 } },
      },
    }),
    settled,
  };
}
