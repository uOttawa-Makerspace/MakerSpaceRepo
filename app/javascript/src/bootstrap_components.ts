import {
  Carousel,
  Collapse,
  Dropdown,
  Modal,
  Offcanvas,
  Popover,
  Tab,
  Toast,
  Tooltip,
} from "bootstrap";
import type { Component } from "bootstrap";
import ScrollBarHelper from "bootstrap/js/src/util/scrollbar.js";

// Bootstrap keeps every component it builds (hints, menus, dialogs, side
// panels, collapses, tabs, toasts and carousels) in a list of its own until
// the component is disposed, and the list holds the component's element: a
// component left behind keeps its whole page in memory for the rest of the
// visit. The components of a page are disposed when Turbo leaves it.
//
// A page may be left with a menu, dialog or side panel open. Turbo keeps a
// copy of the page to show again on the way back, so these are closed first,
// at once and without the events asking to close them (a dialog may ask
// whether to drop its changes). A dialog or panel closed this way sends its
// hidden event, so the page's own handlers empty its form as on any close,
// and the page scrolls again. A toast still shown is hidden and sends its
// hidden event too, so a toast the page removes once hidden is removed. What
// else the page shows (an open collapse, the active tab, the carousel's slide)
// stays as it is.
//
// A dialog or side panel may still be fading in or out, and Bootstrap would
// go on with it after the dispose and fail. Bootstrap ends a fade on the
// transitionend of the element that fades, so those fades are ended first, in
// the order Bootstrap runs them: the backdrop, the dialog, the element itself
// (fading out), then the backdrop again. A fade the user started finishes with
// its usual shown or hidden event. A collapse, toast, carousel slide or tab
// fades in one step, ended the same way once the dialogs are closed (their
// hidden handlers may fold a collapse).

const PANELS = ["", "-sm", "-md", "-lg", "-xl", "-xxl"].map(
  (size) => `.offcanvas${size}`,
);
const OFFCANVAS = PANELS.join(", ");
const OPEN_OFFCANVAS = PANELS.flatMap((panel) =>
  ["show", "showing", "hiding"].map((state) => `${panel}.${state}`),
).join(", ");

// What a kind's close function is given: a component of that kind and its
// element. Written as a method so that a function of one kind's component fits.
type Close = {
  close(component: Component, element: Element): void;
}["close"];
// A component class, the elements that may carry one and how to close it.
type Kind = [component: typeof Component, selector: string, close?: Close];

// The event Bootstrap sends once a component of this kind is hidden.
const hiddenEvent = ([Component]: readonly [Kind[0], ...unknown[]]) =>
  `hidden${Component.EVENT_KEY}`;

const closeMenu = (menu: Dropdown) => menu.hide();
const stopSliding = (carousel: Carousel) => carousel.pause();
const hideToast = (toast: Toast, element: Element) => {
  if (!toast.isShown()) return;
  element.classList.remove("show");
  element.dispatchEvent(new Event(hiddenEvent([Toast]), { bubbles: true }));
};

const DIALOGS: Kind[] = [
  [Modal, ".modal"],
  [Offcanvas, OFFCANVAS],
];
const COMPONENTS: Kind[] = [
  [Tooltip, '[data-bs-toggle="tooltip"]'],
  [Popover, '[data-bs-toggle="popover"]'],
  [Dropdown, '[data-bs-toggle="dropdown"]', closeMenu],
  [Collapse, ".collapse"],
  [Tab, '[role="tab"]'],
  [Toast, ".toast", hideToast],
  [Carousel, ".carousel", stopSliding],
  ...DIALOGS,
];
// The elements a one-step fade runs on, per kind.
const STEP_FADES = [
  ".collapsing", // Collapse, opening or closing
  ".toast.showing", // Toast, showing or hiding
  ".carousel-item.active", // Carousel, the slide being left
  '[role="tab"], .tab-pane', // Tab, the tabs and their panes
].join(", ");

// The elements of the page that carry a component of this kind, with it.
const built = ([Component, selector]: Kind) =>
  [...document.querySelectorAll(selector)]
    .map((element) => [Component.getInstance(element), element] as const)
    .filter(([component]) => component) as [Component, Element][];

const BACKDROPS = ".modal-backdrop, .offcanvas-backdrop";
const endFades = (elements: {
  forEach(callback: (element: Element) => void): void;
}) =>
  elements.forEach((element) =>
    element.dispatchEvent(new Event("transitionend")),
  );

const finishFades = ([, element]: [Component, Element]) => {
  endFades(document.querySelectorAll(BACKDROPS));
  endFades([...element.querySelectorAll(".modal-dialog"), element]);
  endFades(document.querySelectorAll(BACKDROPS));
};

const hideAtOnce = (element: HTMLElement) => {
  element.classList.remove("show");
  element.removeAttribute("aria-modal");
  element.removeAttribute("role");
  if (!element.classList.contains("modal")) return;
  element.style.display = "none";
  element.style.paddingLeft = "";
  element.style.paddingRight = "";
  element.setAttribute("aria-hidden", "true");
};

const closeOpen = (kind: Kind) => {
  const hidden = hiddenEvent(kind);
  built(kind).forEach(([, element]) => {
    if (!element.classList.contains("show")) return;
    hideAtOnce(element as HTMLElement);
    element.dispatchEvent(new Event(hidden, { bubbles: true }));
  });
};

// An open dialog marks the body; an open side panel only itself.
const scrollLocked = () =>
  document.body.classList.contains("modal-open") ||
  document.querySelector(OPEN_OFFCANVAS) !== null;

const disposeEach = (kind: Kind) => {
  const close = kind[2];
  built(kind).forEach(([component, element]) => {
    close?.(component, element);
    component.dispose();
  });
};

export function disposeBootstrapComponents() {
  DIALOGS.flatMap(built).forEach(finishFades);
  const locked = scrollLocked();
  DIALOGS.forEach(closeOpen);
  endFades(document.querySelectorAll(STEP_FADES));
  COMPONENTS.forEach(disposeEach);
  if (!locked) return;
  document.body.classList.remove("modal-open");
  new ScrollBarHelper().reset();
}
