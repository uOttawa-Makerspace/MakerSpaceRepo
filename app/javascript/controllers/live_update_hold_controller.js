import { Controller } from "@hotwired/stimulus";

// Stimulus defines the element accessor at runtime; this tells the type checker.
const TypedController = /** @type {new () => Controller<HTMLElement>} */ (
  /** @type {unknown} */ (Controller)
);

// What Bootstrap marks open: a menu, a popup.
const OPEN = ".dropdown-menu.show, .modal[aria-modal]";

// An element that live updates (Turbo Streams) replace whole. While a menu or a
// popup in it is open, an update waits until that is closed: applied at once it
// would take the menu away from somebody who is choosing from it, and leave a
// popup's backdrop over the page. As each update brings the whole element, only
// the newest one is applied.
export default class extends TypedController {
  hold({ target: stream, detail }) {
    if (stream.getAttribute("target") !== this.element.id) return;

    const render = detail.render;
    detail.render = (update) => {
      this.waiting = () => render(update);
      return this.apply();
    };
  }

  // Choosing a menu entry closes the menu before the browser sends the entry's
  // form. The timer lets that click finish, as a form taken off the page is
  // not sent.
  release() {
    setTimeout(() => this.apply());
  }

  // The update of a page that was left is not for the next page.
  disconnect() {
    this.waiting = null;
  }

  // Focus stays on the same button: closing a menu or a popup puts it back on
  // the one that opened it, which the update replaces. The page does not scroll
  // to the button, as somebody may have scrolled away from it since.
  async apply() {
    if (!this.waiting || this.element.querySelector(OPEN)) return;

    const render = this.waiting;
    const focused = this.element.querySelector(":focus")?.id;
    this.waiting = null;
    await render();
    if (focused)
      document.getElementById(focused)?.focus({ preventScroll: true });
  }
}
