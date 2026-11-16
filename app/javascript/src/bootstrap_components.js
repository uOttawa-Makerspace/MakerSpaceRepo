import { Dropdown, Modal, Offcanvas, Popover, Tooltip } from "bootstrap";
import ScrollBarHelper from "bootstrap/js/src/util/scrollbar.js";

// Bootstrap keeps every component it builds (hints, menus, dialogs and side
// panels) in a list of its own until the component is disposed, and the list
// holds the component's element: a component left behind keeps its whole page
// in memory for the rest of the visit. The components of a page are disposed
// when Turbo leaves it.
//
// A page may be left with a menu, dialog or side panel open. Turbo keeps a
// copy of the page to show again on the way back, so these are closed first,
// at once and without the events closing them by hand sends (a dialog may
// ask whether to drop its changes), and the page scrolls again.
//
// A dialog or side panel may still be fading in or out, and Bootstrap would
// go on with it after the dispose and fail. Bootstrap ends a fade on the
// transitionend of the element that fades, so those fades are ended first, in
// the order Bootstrap runs them: the backdrop, the dialog, the element itself
// (fading out), then the backdrop again. A fade the user started finishes with
// its usual shown or hidden event.

const PANELS = ["", "-sm", "-md", "-lg", "-xl", "-xxl"].map(
  (size) => `.offcanvas${size}`,
);
const OFFCANVAS = PANELS.join(", ");
const OPEN_OFFCANVAS = PANELS.flatMap((panel) =>
  ["show", "showing", "hiding"].map((state) => `${panel}.${state}`),
).join(", ");

const closeMenu = (menu) => menu.hide();

const closeAtOnce = (_dialog, element) => {
  element.classList.remove("show", "showing", "hiding");
  element.removeAttribute("aria-modal");
  element.removeAttribute("role");
  if (!element.classList.contains("modal")) return;
  element.style.display = "none";
  element.style.paddingLeft = "";
  element.style.paddingRight = "";
  element.setAttribute("aria-hidden", "true");
};

const DIALOGS = [
  [Modal, ".modal", closeAtOnce],
  [Offcanvas, OFFCANVAS, closeAtOnce],
];
const COMPONENTS = [
  [Tooltip, '[data-bs-toggle="tooltip"]'],
  [Popover, '[data-bs-toggle="popover"]'],
  [Dropdown, '[data-bs-toggle="dropdown"]', closeMenu],
  ...DIALOGS,
];

// The elements of the page that carry a component of this kind, with it.
const built = ([Component, selector]) =>
  [...document.querySelectorAll(selector)]
    .map((element) => [Component.getInstance(element), element])
    .filter(([component]) => component);

const BACKDROPS = ".modal-backdrop, .offcanvas-backdrop";
const endFades = (elements) =>
  elements.forEach((element) =>
    element.dispatchEvent(new Event("transitionend")),
  );

const finishFades = ([, element]) => {
  endFades(document.querySelectorAll(BACKDROPS));
  endFades([...element.querySelectorAll(".modal-dialog"), element]);
  endFades(document.querySelectorAll(BACKDROPS));
};

// An open dialog marks the body; an open side panel only itself.
const scrollLocked = () =>
  document.body.classList.contains("modal-open") ||
  document.querySelector(OPEN_OFFCANVAS) !== null;

const disposeEach = (kind) => {
  const close = kind[2];
  built(kind).forEach(([component, element]) => {
    close?.(component, element);
    component.dispose();
  });
};

export function disposeBootstrapComponents() {
  DIALOGS.flatMap(built).forEach(finishFades);
  const locked = scrollLocked();
  COMPONENTS.forEach(disposeEach);
  if (!locked) return;
  document.body.classList.remove("modal-open");
  new ScrollBarHelper().reset();
}
