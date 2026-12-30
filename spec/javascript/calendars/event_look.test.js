// @vitest-environment happy-dom
import { describe, expect, it, vi } from "vitest";

import { mutedWeek } from "../../../app/javascript/src/event_look.js";

// The page's controller, as far as the week view asks it.
const page = () => ({
  texts: { nobodyAssigned: "Nobody" },
  decorate: vi.fn(),
  addTooltip: vi.fn(),
});
const event = (props, { title = "Build shift", ...own } = {}) => ({
  title,
  backgroundColor: "",
  ...own,
  extendedProps: props,
});
const staff = (...names) => names.map((name, i) => ({ id: i + 1, name }));
const lines = (info) => {
  const { domNodes } = mutedWeek(page()).eventContent({
    timeText: "",
    ...info,
  });
  return domNodes.map((node) => [node.className, node.textContent]);
};
// The element as far as it is painted: happy-dom drops a style with var() in it.
const mounted = (info, on = page()) => {
  const el = { style: {}, dataset: {} };
  mutedWeek(on).eventDidMount({ el, timeText: "", ...info });
  return el;
};
const muted = (colour) =>
  `color-mix(in srgb, ${colour} var(--mr-color-event-share), var(--mr-color-surface))`;

describe("the lines of an event", () => {
  it("are its title, its time and the first names of its staff", () => {
    const shift = event({ assignedUsers: staff("Ann Lee", "Jean-Luc Roy") });

    expect(lines({ event: shift, timeText: "9:00 – 11:00" })).toEqual([
      ["fc-event-title", "Build shift"],
      ["fc-event-time", "9:00 – 11:00"],
      ["event-people", "Ann, Jean-Luc"],
    ]);
  });

  it("name the staff once when the title is made of them", () => {
    const props = { titleAlone: "✎ Shift", assignedUsers: staff("Ann Lee") };

    expect(
      lines({ event: event(props, { title: "✎ Shift for Ann Lee" }) }),
    ).toEqual([
      ["fc-event-title", "✎ Shift"],
      ["event-people", "Ann"],
    ]);
  });

  it("say in the page's words that nobody is on it, and nothing where the feed says nothing", () => {
    const nobody = [{ id: 0, name: "Unassigned" }];
    // a deleted account has neither
    const gone = [{ id: null, name: null }];

    expect(lines({ event: event({ assignedUsers: nobody }) })).toContainEqual([
      "event-people",
      "Nobody",
    ]);
    expect(lines({ event: event({ assignedUsers: gone }) })).toHaveLength(1);
    expect(
      lines({
        event: event({
          assignedUsers: [...gone, ...staff("Ann Lee", "Bo Ray")],
        }),
      }),
    ).toContainEqual(["event-people", "Ann, Bo"]);
    expect(lines({ event: event({}) })).toHaveLength(1);
  });

  it("go in as text", () => {
    const [[, title]] = lines({ event: event({}, { title: "<b>Lab</b>" }) });

    expect(title).toBe("<b>Lab</b>");
  });
});

describe("the colours of an event", () => {
  it("are a muted stripe for each of its staff, with an edge in the first colour", () => {
    const background =
      "linear-gradient(to right, #f00 0%, #f00 50%, #0f0 50%, #0f0 100%); opacity: 0.8;";
    const el = mounted({ event: event({ background, draft: true }) });

    expect(el.style.background).toBe(
      `linear-gradient(to right, ${muted("#f00")} 0% 50%, ${muted("#0f0")} 50% 100%)`,
    );
    expect(el.style.borderColor).toBe("#f00");
    expect(el.dataset.muted).toBe("draft");
  });

  it("are the calendar's for an imported event, which keeps the page's own without one", () => {
    const own = mounted({ event: event({}, { backgroundColor: "#00f" }) });

    expect(own.style.background).toBe(
      `linear-gradient(to right, ${muted("#00f")} 0% 100%)`,
    );
    expect(own.dataset.muted).toBe("event");
    expect(mounted({ event: event({}) }).dataset.muted).toBeUndefined();
  });
});

describe("the tooltip of an event", () => {
  it("has the title, the time and the whole names, which the lines may cut", () => {
    const on = page();
    const shift = event({
      titleAlone: "Shift",
      assignedUsers: staff("Ann Lee", "Bob Ray"),
    });
    const info = { event: shift, timeText: "9:00 – 11:00" };
    mounted(info, on);

    expect(on.addTooltip).toHaveBeenCalledWith(
      expect.objectContaining(info),
      "Shift · 9:00 – 11:00 · Ann Lee, Bob Ray",
    );
  });
});

describe("the outline of a time being chosen", () => {
  it("is drawn by the page", () => {
    const on = page();
    const outline = { event: event({}), isMirror: true };
    const el = mounted(outline, on);

    expect(on.decorate).toHaveBeenCalledWith(expect.objectContaining(outline));
    expect(on.addTooltip).not.toHaveBeenCalled();
    expect(el.dataset.muted).toBeUndefined();
    expect(mutedWeek(on).eventContent(outline)).toBe(true);
  });
});
