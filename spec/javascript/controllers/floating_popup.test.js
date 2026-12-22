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

  const fire = (type, relatedTarget = null) =>
    trigger.dispatchEvent(
      Object.assign(new Event(type), type === "focusout" && { relatedTarget }),
    );
  const open = () => poppers.filter((popper) => !popper.destroyed);

  async function start(overflow = "auto") {
    document.body.innerHTML = `<div class="table-scroll" style="overflow-x: ${overflow}">
      <div tabindex="0" data-controller="floating-popup">
        <div data-floating-popup-target="popup"><a href="#">A user</a></div>
      </div></div><button></button>`;
    trigger = document.querySelector("[data-controller]");
    link = trigger.querySelector("a");
    outside = document.querySelector("button");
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

  it("lets go when the pointer leaves, or the focus moves away", async () => {
    await start();
    fire("mouseenter");
    fire("mouseleave");
    expect(open()).toHaveLength(0);

    fire("focusin");
    fire("focusout", outside);
    expect(open()).toHaveLength(0);
  });

  it("keeps the popup while the focus stays inside", async () => {
    await start();
    fire("focusin");
    fire("focusout", link);
    expect(open()).toHaveLength(1);

    link.focus();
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
