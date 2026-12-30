import { Controller } from "@hotwired/stimulus";
import { createPopper } from "@popperjs/core";
import type { Instance } from "@popperjs/core";

// A popup the stylesheet shows while its element is hovered or has the keyboard
// focus (a click alone does not count). Inside a table that can scroll it would
// be cut off at the edge of the box, so there it is placed against the window
// while it shows. Elsewhere the stylesheet's own placing stays.
export default class extends Controller<HTMLElement> {
  static targets = ["popup"];
  declare readonly popupTarget: HTMLElement;
  declare popper: Instance | null | undefined;

  connect() {
    this.show = this.show.bind(this);
    this.hide = this.hide.bind(this);
    this.listen("addEventListener");
  }

  disconnect() {
    this.listen("removeEventListener");
    this.release();
  }

  listen(method: "addEventListener" | "removeEventListener") {
    ["mouseenter", "focusin", "keydown"].forEach((type) =>
      this.element[method](type, this.show),
    );
    ["mouseleave", "focusout"].forEach((type) =>
      this.element[method](type, this.hide),
    );
  }

  show(event: Event) {
    // A click gives the focus too, which does not count until a key is pressed.
    const shown = event.type === "mouseenter" || this.keyboardFocused;
    if (!shown || this.popper || !this.clipped) return;
    // Beside its name, so it does not cover the name below.
    this.popper = createPopper(this.element, this.popupTarget, {
      strategy: "fixed",
      placement: "right-start",
      modifiers: [
        {
          name: "flip",
          options: { fallbackPlacements: ["left-start", "bottom"] },
        },
      ],
    });
  }

  // The stylesheet still shows the popup after one of the two ends: the pointer
  // resting on the element when the focus leaves, or the keyboard focus inside
  // it when the pointer does. Moving the focus inside the element keeps it too.
  hide(event: Event & { relatedTarget?: EventTarget | null }) {
    const stays =
      event.type === "focusout"
        ? this.element.matches(":hover") ||
          this.element.contains(event.relatedTarget as Node | null)
        : this.keyboardFocused;
    if (!stays) this.release();
  }

  get keyboardFocused() {
    return (
      this.element.matches(":focus-visible") ||
      this.element.querySelector(":focus-visible") !== null
    );
  }

  release() {
    this.popper?.destroy();
    this.popper = null;
  }

  get clipped() {
    const box = this.element.closest(".table-scroll");
    return box !== null && getComputedStyle(box).overflowX !== "visible";
  }
}
