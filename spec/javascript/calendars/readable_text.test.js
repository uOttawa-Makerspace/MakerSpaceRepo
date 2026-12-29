// @vitest-environment happy-dom
import { describe, expect, it, vi } from "vitest";

import {
  contrast,
  inkFor,
  readableText,
  rgbColours,
} from "../../../app/javascript/src/readable_text.js";

const YELLOW = [255, 215, 0];
const LIGHT_GREEN = [144, 238, 144];
const NAVY = [27, 20, 100];
const BLUE = [55, 136, 216];
const RED = [204, 51, 0];

describe("contrast", () => {
  it("is 21 between black and white, either way round, and 1 for one colour", () => {
    expect(contrast([0, 0, 0], [255, 255, 255])).toBeCloseTo(21);
    expect(contrast([255, 255, 255], [0, 0, 0])).toBeCloseTo(21);
    expect(contrast(RED, RED)).toBe(1);
  });
});

describe("rgbColours", () => {
  it("reads each colour of a background, leaving transparent ones out", () => {
    const gradient =
      "linear-gradient(to right, rgb(255, 215, 0) 0%, rgba(27, 20, 100, 1) 50%, rgba(0, 0, 0, 0) 100%)";

    expect(rgbColours(gradient)).toEqual([YELLOW, NAVY]);
    expect(rgbColours("rgba(0, 0, 0, 0)")).toEqual([]);
    expect(rgbColours("none")).toEqual([]);
  });
});

describe("inkFor", () => {
  it.each([
    ["yellow", [YELLOW], "dark"],
    ["light green", [LIGHT_GREEN], "dark"],
    ["navy", [NAVY], "light"],
    ["the usual blue", [BLUE], "dark"],
    ["two light colours", [YELLOW, LIGHT_GREEN], "dark"],
    ["two dark colours", [NAVY, RED], "light"],
    ["a light and a dark colour", [YELLOW, NAVY], "plate"],
  ])("on %s is %s", (_name, colours, ink) => {
    expect(inkFor(colours)).toBe(ink);
  });

  it("gives an ink of at least 4.5 to 1 on any one colour", () => {
    for (let level = 0; level <= 255; level += 5) {
      const colour = [level, level, level];
      const ink = inkFor([colour]) === "dark" ? [0, 0, 0] : [255, 255, 255];
      expect(contrast(ink, colour)).toBeGreaterThanOrEqual(4.5);
    }
  });

  it("counts the page a faded event lets through, in both themes", () => {
    expect(inkFor([RED])).toBe("light");
    expect(inkFor([RED], 0.8)).toBe("plate");
  });
});

describe("readableText", () => {
  const styled = (style) => {
    vi.stubGlobal("getComputedStyle", () => ({
      backgroundImage: "none",
      backgroundColor: "rgba(0, 0, 0, 0)",
      ...style,
    }));
    const element = document.createElement("div");
    readableText(element);
    return element.dataset.ink;
  };

  it("marks the ink of a plain background and of stripes", () => {
    expect(styled({ backgroundColor: "rgb(27, 20, 100)" })).toBe("light");
    expect(
      styled({
        backgroundImage:
          "linear-gradient(to right, rgb(255, 215, 0) 0%, rgb(255, 215, 0) 100%)",
      }),
    ).toBe("dark");
  });

  it("leaves an event without a background as it is", () => {
    expect(styled({})).toBeUndefined();
  });
});
