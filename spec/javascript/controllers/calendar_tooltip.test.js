// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Tooltip } from "bootstrap";

const { default: CalendarFrame } =
  await import("../../../app/javascript/src/calendar_frame_controller.js");

afterEach(() => {
  vi.useRealTimers();
  document.body.innerHTML = "";
});

describe("an event's tooltip", () => {
  // Leaving an event and pressing Next at once: FullCalendar takes the event
  // off while its tooltip is on the way out.
  it("can be disposed as soon as it was hidden", () => {
    vi.useFakeTimers();
    const el = document.body.appendChild(document.createElement("div"));
    CalendarFrame.prototype.addTooltip({
      el,
      event: { title: "Shift", extendedProps: {} },
    });
    const tooltip = Tooltip.getInstance(el);
    tooltip.show();
    vi.runAllTimers();
    expect(document.querySelector(".tooltip").textContent).toBe("Shift");

    tooltip.hide();
    tooltip.dispose();

    expect(() => vi.runAllTimers()).not.toThrow();
    expect(document.querySelector(".tooltip")).toBeNull();
  });
});
