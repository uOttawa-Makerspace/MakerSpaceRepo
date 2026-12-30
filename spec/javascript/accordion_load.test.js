// @vitest-environment happy-dom
import { beforeEach, describe, expect, it } from "vitest";

await import("../../app/javascript/src/accordion-load.js");

const PAGE = `
<button id="open-btn" data-bs-toggle="collapse" data-bs-target="#open-panel" aria-expanded="false"></button>
<div id="open-panel" class="collapse"></div>
<button id="shut-btn" data-bs-toggle="collapse" data-bs-target="#shut-panel" aria-expanded="true"></button>
<div id="shut-panel" class="collapse show"></div>
<div id="forgetful-panel" class="collapse" data-forget-state></div>`;

const load = () => document.dispatchEvent(new Event("turbo:load"));

describe("accordion state restore", () => {
  beforeEach(() => {
    localStorage.clear();
    document.body.innerHTML = PAGE;
  });

  it("opens a stored-open panel and sets aria-expanded on its trigger", () => {
    localStorage.setItem(
      location.pathname,
      JSON.stringify({ "open-panel": true }),
    );
    load();
    expect(
      document.getElementById("open-panel").classList.contains("show"),
    ).toBe(true);
    expect(
      document.getElementById("open-btn").getAttribute("aria-expanded"),
    ).toBe("true");
  });

  it("closes a stored-closed panel and sets aria-expanded to false", () => {
    localStorage.setItem(
      location.pathname,
      JSON.stringify({ "shut-panel": false }),
    );
    load();
    expect(
      document.getElementById("shut-panel").classList.contains("show"),
    ).toBe(false);
    expect(
      document.getElementById("shut-btn").getAttribute("aria-expanded"),
    ).toBe("false");
  });

  it("ignores stored panels missing from the page and unparsable storage", () => {
    localStorage.setItem(location.pathname, JSON.stringify({ gone: true }));
    expect(load).not.toThrow();
    localStorage.setItem(location.pathname, "{not json");
    expect(load).not.toThrow();
    localStorage.setItem(location.pathname, "null");
    expect(load).not.toThrow();
    expect(
      document.getElementById("open-btn").getAttribute("aria-expanded"),
    ).toBe("false");
  });

  it("ignores a stored-closed panel missing from the page", () => {
    localStorage.setItem(location.pathname, JSON.stringify({ gone: false }));
    expect(load).not.toThrow();
    expect(
      document.getElementById("shut-panel").classList.contains("show"),
    ).toBe(true);
  });

  it("remembers a panel closed on a page with nothing stored yet", () => {
    load();
    document
      .getElementById("shut-panel")
      .dispatchEvent(new Event("hide.bs.collapse"));
    expect(JSON.parse(localStorage.getItem(location.pathname))).toEqual({
      "shut-panel": false,
    });
  });

  it("remembers each panel's last change beside what was stored", () => {
    localStorage.setItem(location.pathname, JSON.stringify({ gone: true }));
    load();
    const panel = document.getElementById("open-panel");
    panel.dispatchEvent(new Event("show.bs.collapse"));
    expect(JSON.parse(localStorage.getItem(location.pathname))).toEqual({
      gone: true,
      "open-panel": true,
    });
    panel.dispatchEvent(new Event("hide.bs.collapse"));
    expect(JSON.parse(localStorage.getItem(location.pathname))).toEqual({
      gone: true,
      "open-panel": false,
    });
  });

  it("starts afresh over an unparsable store when a panel is opened", () => {
    localStorage.setItem(location.pathname, "{not json");
    load();
    document
      .getElementById("open-panel")
      .dispatchEvent(new Event("show.bs.collapse"));
    expect(JSON.parse(localStorage.getItem(location.pathname))).toEqual({
      "open-panel": true,
    });
  });

  it("does not remember a panel marked to start as the page drew it", () => {
    load();
    document
      .getElementById("forgetful-panel")
      .dispatchEvent(new Event("show.bs.collapse"));
    expect(localStorage.getItem(location.pathname)).toBeNull();
  });

  it("leaves a marked panel as the page drew it, whatever an earlier visit stored", () => {
    localStorage.setItem(
      location.pathname,
      JSON.stringify({ "forgetful-panel": true }),
    );
    load();
    expect(
      document.getElementById("forgetful-panel").classList.contains("show"),
    ).toBe(false);
  });
});
