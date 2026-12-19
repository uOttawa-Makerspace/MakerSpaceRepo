// @vitest-environment happy-dom
import { describe, expect, it, vi } from "vitest";

await import("../../../app/javascript/entrypoints/exams.js");

describe("exam page", () => {
  it("reloads the page from the server when the browser goes back or forward, once the document has loaded", () => {
    const reload = vi.fn();
    vi.spyOn(window, "location", "get").mockReturnValue({ reload });

    window.dispatchEvent(new Event("popstate"));
    expect(reload).not.toHaveBeenCalled();

    document.dispatchEvent(new Event("DOMContentLoaded"));
    window.dispatchEvent(new Event("popstate"));
    expect(reload).toHaveBeenCalledWith(true);
  });
});
