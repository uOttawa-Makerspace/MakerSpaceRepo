// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

const poppers = vi.hoisted(() => []);
vi.mock("@popperjs/core", () => ({
  createPopper: (reference, popup, options) => {
    const popper = { reference, popup, options, destroyed: false };
    popper.destroy = () => (popper.destroyed = true);
    poppers.push(popper);
    return popper;
  },
}));

import FloatingPopupController from "../../../app/javascript/controllers/floating_popup_controller.js";

describe("floating-popup", () => {
  let application;
  let trigger;
  let link;
  let outside;

  // What the browser would answer for :hover and :focus-visible, which the test
  // DOM cannot be put into.
  let hovered;
  let keyboard;

  const fire = (type, relatedTarget = null) =>
    trigger.dispatchEvent(
      Object.assign(new Event(type), type === "focusout" && { relatedTarget }),
    );
  function fakeState(element) {
    const matches = element.matches.bind(element);
    element.matches = (selector) => {
      if (selector === ":hover") return hovered;
      if (selector === ":focus-visible") return keyboard === element;
      return matches(selector);
    };
  }
  const open = () => poppers.filter((popper) => !popper.destroyed);

  async function start(overflow = "auto") {
    document.body.innerHTML = `<div class="table-scroll" style="overflow-x: ${overflow}">
      <div tabindex="0" data-controller="floating-popup">
        <div data-floating-popup-target="popup"><a href="#">A user</a></div>
      </div></div><button></button>`;
    trigger = document.querySelector("[data-controller]");
    link = trigger.querySelector("a");
    outside = document.querySelector("button");
    hovered = false;
    keyboard = trigger;
    fakeState(trigger);
    fakeState(link);
    const query = trigger.querySelector.bind(trigger);
    trigger.querySelector = (selector) =>
      selector === ":focus-visible"
        ? trigger.contains(keyboard) && keyboard !== trigger
          ? keyboard
          : null
        : query(selector);
    application = Application.start();
    application.register("floating-popup", FloatingPopupController);
    await vi.waitFor(() =>
      expect(
        application.getControllerForElementAndIdentifier(
          trigger,
          "floating-popup",
        ),
      ).not.toBeNull(),
    );
  }

  beforeEach(() => (poppers.length = 0));

  afterEach(() => {
    application.stop();
    document.body.innerHTML = "";
  });

  it.each(["mouseenter", "focusin"])(
    "places the popup against the window on %s inside a box that clips",
    async (type) => {
      await start();
      fire(type);
      fire(type);

      expect(poppers).toHaveLength(1);
      expect(poppers[0].reference).toBe(trigger);
      expect(poppers[0].popup).toBe(trigger.firstElementChild);
      expect(poppers[0].options.strategy).toBe("fixed");
      expect(poppers[0].options.placement).toBe("right-start");
      expect(
        poppers[0].options.modifiers[0].options.fallbackPlacements,
      ).toEqual(["left-start", "bottom"]);
    },
  );

  it("leaves the popup to the stylesheet when the box does not clip", async () => {
    await start("visible");
    fire("mouseenter");

    expect(poppers).toHaveLength(0);
  });

  it("leaves the popup to the stylesheet outside a table box", async () => {
    await start();
    trigger.parentElement.className = "";
    fire("mouseenter");

    expect(poppers).toHaveLength(0);
  });

  it("leaves a focus that came from a click to the pointer", async () => {
    await start();
    keyboard = null;
    fire("focusin");
    expect(poppers).toHaveLength(0);

    fire("mouseenter");
    fire("mouseleave");
    expect(open()).toHaveLength(0);
  });

  it("places the popup when a key turns a click's focus into the keyboard's", async () => {
    await start();
    keyboard = null;
    fire("focusin");
    fire("keydown");
    expect(poppers).toHaveLength(0);

    keyboard = trigger;
    fire("keydown");
    expect(open()).toHaveLength(1);
  });

  it("lets go when the pointer leaves, or the focus moves away", async () => {
    await start();
    keyboard = null;
    fire("mouseenter");
    fire("mouseleave");
    expect(open()).toHaveLength(0);

    keyboard = trigger;
    fire("focusin");
    keyboard = null;
    fire("focusout", outside);
    expect(open()).toHaveLength(0);
  });

  it("keeps the popup under a resting pointer when the focus leaves", async () => {
    await start();
    fire("mouseenter");
    hovered = true;
    fire("focusout", outside);

    expect(open()).toHaveLength(1);
  });

  it("keeps the popup while the keyboard focus stays inside", async () => {
    await start();
    fire("focusin");
    fire("focusout", link);
    expect(open()).toHaveLength(1);

    keyboard = link;
    fire("mouseleave");
    expect(open()).toHaveLength(1);

    keyboard = trigger;
    fire("mouseleave");
    expect(open()).toHaveLength(1);
  });

  it("lets go and stops listening when it leaves the page", async () => {
    await start();
    fire("mouseenter");
    trigger.removeAttribute("data-controller");
    await vi.waitFor(() => expect(open()).toHaveLength(0));

    fire("mouseenter");
    expect(poppers).toHaveLength(1);
  });
});
