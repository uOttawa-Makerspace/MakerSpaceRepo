import { describe, expect, it } from "vitest";
import { counted } from "../../app/javascript/src/counted.js";

const forms = { one: "%{count} person", other: "%{count} people" };

describe("counted", () => {
  it("takes the plural form of the language, with the number written its way", () => {
    expect([0, 1, 2, 1200].map((n) => counted(forms, n, "en"))).toEqual([
      "0 people",
      "1 person",
      "2 people",
      "1,200 people",
    ]);
    // French counts none as one
    expect(counted(forms, 0, "fr")).toBe("0 person");
  });

  it("takes the general form where the text has no other", () => {
    expect(counted({ other: "%{count} away" }, 1, "en")).toBe("1 away");
  });
});
