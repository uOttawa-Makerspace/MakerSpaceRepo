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

// The panels of this page a visitor opened (true) or closed (false), by id.
// Nothing stored, or something unreadable, counts as none.
function storedPanels(): Record<string, unknown> {
  try {
    return JSON.parse(localStorage.getItem(location.pathname) || "{}") ?? {};
  } catch {
    return {};
  }
}

function rememberPanel(event: Event, open: boolean) {
  const panels = { ...storedPanels(), [(event.target as Element).id]: open };
  localStorage.setItem(location.pathname, JSON.stringify(panels));
}

document.addEventListener("turbo:load", () => {
  Object.entries(storedPanels()).forEach(([id, open]) => {
    const panel = document.getElementById(id);
    if (typeof open === "boolean" && panel && isRemembered(panel)) {
      setPanelOpen(panel, open);
    }
  });

  [...document.getElementsByClassName("collapse")]
    .filter(isRemembered)
    .forEach((panel) => {
      panel.addEventListener("show.bs.collapse", (event) =>
        rememberPanel(event, true),
      );
      panel.addEventListener("hide.bs.collapse", (event) =>
        rememberPanel(event, false),
      );
    });
});
