import { Controller } from "@hotwired/stimulus";
import { createPopper } from "@popperjs/core";

// Stimulus defines the target accessors at runtime; this tells the type checker.
const TypedController = /** @type {new () => Controller<HTMLElement> & {
  popupTarget: HTMLElement,
}} */ (/** @type {unknown} */ (Controller));

// A popup the stylesheet shows while its element is hovered or has the focus.
// Inside a table that can scroll it would be cut off at the edge of the box, so
// there it is placed against the window while it shows. Elsewhere the
// stylesheet's own placing stays.
export default class extends TypedController {
  static targets = ["popup"];

  connect() {
    this.show = this.show.bind(this);
    this.hide = this.hide.bind(this);
    this.listen("addEventListener");
  }

  disconnect() {
    this.listen("removeEventListener");
    this.release();
  }

  listen(method) {
    ["mouseenter", "focusin"].forEach((type) =>
      this.element[method](type, this.show),
    );
    ["mouseleave", "focusout"].forEach((type) =>
      this.element[method](type, this.hide),
    );
  }

  show() {
    if (this.popper || !this.clipped) return;
    this.popper = createPopper(this.element, this.popupTarget, {
      strategy: "fixed",
      placement: "bottom",
    });
  }

  // Leaving with the pointer keeps the popup of a focused element, and moving
  // the focus inside the element keeps it too.
  hide(event) {
    const staysOn =
      event.type === "focusout" ? event.relatedTarget : document.activeElement;
    if (!this.element.contains(staysOn)) this.release();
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
