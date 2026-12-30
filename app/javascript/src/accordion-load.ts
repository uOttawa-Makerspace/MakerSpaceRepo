/**
 * This class stores information about accordion states in local storage and sets states on page load.
 */

// Opens or closes a restored panel and keeps aria-expanded on its trigger buttons in step.
const setPanelOpen = (panel: Element, open: boolean) => {
  panel.classList.toggle("show", open);
  document
    .querySelectorAll(
      `[data-bs-toggle="collapse"][data-bs-target="#${CSS.escape(panel.id)}"]`,
    )
    .forEach((trigger) => trigger.setAttribute("aria-expanded", String(open)));
};

// A panel marked data-forget-state starts as the page drew it on every load,
// whatever an earlier visit stored for it.
const isRemembered = (panel: Element) =>
  !panel.hasAttribute("data-forget-state");

document.addEventListener("turbo:load", () => {
  let storageString = localStorage.getItem(location.pathname);
  let storage: Record<string, unknown>;
  if (storageString) {
    try {
      storage = JSON.parse(storageString);
    } catch {
      storage = {};
    }
    Object.entries(storage).forEach(([id, open]) => {
      const panel = document.getElementById(id);
      if (typeof open === "boolean" && panel && isRemembered(panel)) {
        setPanelOpen(panel, open);
      }
    });
  }
  const collapseElements = [
    ...document.getElementsByClassName("collapse"),
  ].filter(isRemembered);
  collapseElements.forEach((collapseElement) => {
    collapseElement.addEventListener("show.bs.collapse", (event) => {
      let storageString = localStorage.getItem(location.pathname);
      let storage: Record<string, unknown>;
      if (storageString) {
        try {
          storage = JSON.parse(storageString);
        } catch {
          storage = {};
        }
      } else {
        storage = {};
      }
      storage[(event.target as Element).id] = true;
      localStorage.setItem(location.pathname, JSON.stringify(storage));
    });
    collapseElement.addEventListener("hide.bs.collapse", (event) => {
      let storageString = localStorage.getItem(location.pathname);
      let storage: Record<string, unknown>;
      if (storageString) {
        try {
          storage = JSON.parse(storageString);
        } catch {
          storage = {};
        }
      } else {
        storage = {};
      }
      storage[(event.target as Element).id] = false;
      localStorage.setItem(location.pathname, JSON.stringify(storage));
    });
  });
});
