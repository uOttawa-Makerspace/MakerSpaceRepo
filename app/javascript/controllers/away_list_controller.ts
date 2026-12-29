import { Controller } from "@hotwired/stimulus";
import type { ActionEvent } from "@hotwired/stimulus";

// The list of who is away, beside the button of one piece of the away bar
// (away_list_markup.js). A pointer resting on the button opens it, until the
// pointer leaves both. A press, by pointer or key, keeps it open, until another
// list opens or the browser closes it on Escape or a press elsewhere. Picking a row dispatches
// "away-list:pick" with its id.

// How far the list is kept from the edges of the window, in pixels.
const EDGE = 8;
// How far above the pointer the list starts, so that going straight across the
// bar reaches it.
const ABOVE = 20;
// How long the pointer rests before the list opens (one that crosses the bar on
// its way to an event does not), and how long it has to get to the list.
const PAUSE_MS = 150;
// A pointer moved this far while it is down chooses a time on the calendar (its
// selectMinDistance); it does not press the button.
const DRAG = 15;

export default class extends Controller<HTMLElement> {
  static targets = ["button", "list"];
  declare readonly buttonTarget: HTMLButtonElement;
  declare readonly listTarget: HTMLElement;
  declare timer: ReturnType<typeof setTimeout> | undefined;
  declare isOpen: boolean;
  declare isKept: boolean;
  declare pressedAt: [x: number, y: number] | null | undefined;
  declare wasDragged: boolean;
  declare below: number;

  disconnect() {
    clearTimeout(this.timer);
    this.isOpen = false;
  }

  enter() {
    clearTimeout(this.timer);
  }

  // A move with no button down begins afresh: the press before it is over.
  point({ buttons, clientX, clientY }: PointerEvent) {
    if (buttons) {
      if (this.isDrag(clientX, clientY)) this.dragged();
      return;
    }
    this.pressedAt = null;
    this.wasDragged = false;
    this.soon(() => this.open(clientY));
  }

  leave({ buttons }: PointerEvent) {
    if (buttons && this.pressedAt) this.dragged();
    else this.soon(() => this.isKept || this.close());
  }

  soon(act: () => void) {
    clearTimeout(this.timer);
    this.timer = setTimeout(act, PAUSE_MS);
  }

  // Pressed before the list opened by itself: it waits for the release, since the
  // press may begin a drag.
  pressStarted({ clientX, clientY }: PointerEvent) {
    clearTimeout(this.timer);
    this.pressedAt = [clientX, clientY];
    this.wasDragged = false;
  }

  // Not while it is down in the list, where nothing was pressed.
  isDrag(clientX: number, clientY: number) {
    if (!this.pressedAt) return false;
    const [x, y] = this.pressedAt;
    return Math.hypot(clientX - x, clientY - y) >= DRAG;
  }

  // The list would lie over the time being chosen.
  dragged() {
    this.pressedAt = null;
    this.wasDragged = true;
    this.close();
  }

  // A press from the keyboard (no pointer clicks) goes on into the list. A screen
  // reader may send a click without the pointer going down before it.
  press({ detail, clientY }: MouseEvent) {
    const byKey = detail === 0;
    if (!byKey && this.wasDragged) return;
    this.pressedAt = null;
    this.open(byKey ? 0 : clientY);
    this.keep();
    if (byKey) this.firstStop().focus();
  }

  firstStop() {
    return this.listTarget.querySelector("button") ?? this.listTarget;
  }

  // Pressed open, or with the keyboard in it: a pointer that leaves does not
  // close it.
  keep() {
    this.isKept = true;
  }

  blurred({ relatedTarget }: FocusEvent) {
    if (relatedTarget && !this.element.contains(relatedTarget as Node))
      this.close();
  }

  pick({ params: { id } }: ActionEvent) {
    this.close();
    this.dispatch("pick", { detail: { id: String(id) } });
  }

  // `pointedAt` is how far down the window the pointer is.
  open(pointedAt: number) {
    if (this.isOpen) return;
    const { top } = this.buttonTarget.getBoundingClientRect();
    this.below = Math.max(0, pointedAt - ABOVE - top);
    this.listTarget.showPopover();
    this.place();
  }

  close() {
    this.listTarget.hidePopover();
  }

  // The list is about to open or close, here or by the browser itself (Escape,
  // a press elsewhere, another list opened). Heard before it does, so that a
  // press that follows at once opens it again.
  toggled({ newState }: ToggleEvent) {
    this.isOpen = newState === "open";
    this.isKept = false;
    this.buttonTarget.setAttribute("aria-expanded", String(this.isOpen));
  }

  // A press in the list keeps to it.
  contain() {}

  // The page moved under the list. The list's own scroll moves nothing.
  scrolled({ target }: Event) {
    if (target !== this.listTarget) this.place();
  }

  // Beside the button and within the window, never over it: the pointer is on
  // it, and the press that follows must not land on a row. Where neither side
  // is wide enough, the list takes the wider one and is that narrow.
  place() {
    if (!this.isOpen) return;
    const list = this.listTarget;
    const button = this.buttonTarget.getBoundingClientRect();
    const { clientWidth, clientHeight } = document.documentElement;
    list.style.width = "";
    const wanted = list.offsetWidth;
    const right = clientWidth - button.right - EDGE;
    const left = button.left - EDGE;
    const onRight = wanted <= right || right >= left;
    const width = Math.min(wanted, onRight ? right : left);
    if (width < wanted) list.style.width = `${width}px`;
    const beside = onRight ? button.right : button.left - width;
    list.style.left = `${within(beside, clientWidth - width - EDGE)}px`;
    const most = clientHeight - list.offsetHeight - EDGE;
    list.style.top = `${within(button.top + this.below, most)}px`;
  }
}

const within = (position: number, most: number) =>
  Math.max(EDGE, Math.min(position, most));
