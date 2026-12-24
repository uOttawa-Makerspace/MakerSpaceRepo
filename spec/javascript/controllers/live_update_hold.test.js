// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";
import LiveUpdateHold from "../../../app/javascript/controllers/live_update_hold_controller.js";

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const $ = (id) => document.getElementById(id);
const shown = () => $("people").dataset.version;

const people = (version) => `
  <div id="people" data-version="${version}" data-controller="live-update-hold"
       data-action="turbo:before-stream-render@document->live-update-hold#hold
                    hidden.bs.dropdown->live-update-hold#release hidden.bs.modal->live-update-hold#release">
    <button id="toggle-1"></button><div class="dropdown-menu" id="menu-1"></div>
    <button id="toggle-2"></button><div class="dropdown-menu" id="menu-2"></div>
    <div class="modal" id="popup"></div>
  </div>`;

const openMenu = (row) => $(`menu-${row}`).classList.add("show");

// As Bootstrap closes a menu: the class goes, then its button announces it.
function closeMenu(row) {
  $(`menu-${row}`).classList.remove("show");
  $(`toggle-${row}`).dispatchEvent(
    new Event("hidden.bs.dropdown", { bubbles: true }),
  );
}

// As Turbo renders a stream: it announces it, then calls the render it was
// left with, which replaces the element.
function arrive(version, target = "people") {
  const stream = document.createElement("turbo-stream");
  stream.setAttribute("target", target);
  document.body.append(stream);
  const event = new CustomEvent("turbo:before-stream-render", {
    bubbles: true,
    detail: {
      render: async (update) => {
        rendered.push(version);
        const element = $(update.getAttribute("target"));
        element.outerHTML = target === "people" ? people(version) : "";
      },
    },
  });
  stream.dispatchEvent(event);
  event.detail.render(stream);
}
const rendered = [];

beforeEach(async () => {
  document.body.innerHTML = `${people("page")}<div id="others"></div>`;
  application = Application.start();
  application.register("live-update-hold", LiveUpdateHold);
  await settle();
});

afterEach(() => {
  vi.useRealTimers();
  application.stop();
  document.body.innerHTML = "";
  rendered.length = 0;
});

describe("live-update-hold", () => {
  it("applies each update at once while nothing is open", async () => {
    arrive("first");
    expect(shown()).toBe("first");
    await settle();
    arrive("second");
    expect(shown()).toBe("second");
  });

  it("waits while a menu is open and then applies the newest update only", async () => {
    openMenu(1);
    arrive("first");
    arrive("second");
    await settle();
    expect(shown()).toBe("page");

    closeMenu(1);
    await settle();
    expect(rendered).toEqual(["second"]);
  });

  it("does not put an older update back when a newer one arrives as the menu closes", async () => {
    openMenu(1);
    arrive("first");
    closeMenu(1);
    arrive("second");
    await settle();
    expect(rendered).toEqual(["second"]);
  });

  it("waits while a popup is open", async () => {
    $("popup").setAttribute("aria-modal", "true");
    arrive("first");
    await settle();
    expect(shown()).toBe("page");

    $("popup").removeAttribute("aria-modal");
    $("popup").dispatchEvent(new Event("hidden.bs.modal", { bubbles: true }));
    await settle();
    expect(shown()).toBe("first");
  });

  it("lets the click that closed the menu finish before it applies the update", async () => {
    openMenu(1);
    arrive("first");
    vi.useFakeTimers();
    closeMenu(1);
    await Promise.resolve();
    expect(shown()).toBe("page");

    await vi.runAllTimersAsync();
    expect(shown()).toBe("first");
  });

  it("goes on waiting when another menu was opened instead", async () => {
    openMenu(1);
    arrive("first");
    openMenu(2);
    closeMenu(1);
    await settle();
    expect(shown()).toBe("page");

    closeMenu(2);
    await settle();
    expect(shown()).toBe("first");
  });

  it("does nothing when a menu closes and no update has come", async () => {
    openMenu(1);
    closeMenu(1);
    await settle();
    expect(shown()).toBe("page");
  });

  it("keeps the focus on the button the menu belongs to", async () => {
    openMenu(1);
    arrive("first");
    $("toggle-1").focus();
    closeMenu(1);
    await settle();
    expect(shown()).toBe("first");
    expect(document.activeElement).toBe($("toggle-1"));
  });

  it("leaves the focus alone when it is elsewhere, or on something without an id", async () => {
    $("others").innerHTML = `<input id="search">`;
    $("search").focus();
    arrive("first");
    await settle();
    expect(document.activeElement).toBe($("search"));

    $("toggle-1").removeAttribute("id");
    $("people").querySelector("button").focus();
    arrive("second");
    await settle();
    expect(document.activeElement).toBe(document.body);
  });

  it("drops a waiting update when the page is left", async () => {
    openMenu(1);
    arrive("first");
    closeMenu(1);
    $("people").outerHTML = people("next page");
    await settle();
    expect(shown()).toBe("next page");
    expect(rendered).toEqual([]);
  });

  it("does not hold an update of another element", () => {
    openMenu(1);
    arrive("elsewhere", "others");
    expect(rendered).toEqual(["elsewhere"]);
  });
});
