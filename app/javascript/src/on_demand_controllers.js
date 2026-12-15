import { identifierForGlobKey } from "stimulus-vite-helpers";

// Registers each controller of `loaders` (an import.meta.glob of controller
// files, not eager) the first time an element on the page names it: on the
// page as served, or added later by a Turbo visit or a Turbo Stream. A page
// downloads such a controller, and the large library it brings, only when it
// uses it. Each controller is loaded at most once.
export function registerOnDemand(application, loaders) {
  const pending = new Map(
    Object.entries(loaders).map(([key, load]) => [
      identifierForGlobKey(key),
      load,
    ]),
  );

  const register = (identifier) => {
    const load = pending.get(identifier);
    if (!load) return;
    pending.delete(identifier);
    load().then((module) => application.register(identifier, module.default));
  };

  const registerNamedIn = (node) => {
    for (const element of elementsNaming(node)) {
      element.dataset.controller.split(/\s+/).forEach(register);
    }
  };

  registerNamedIn(document.documentElement);
  new MutationObserver((records) => {
    for (const record of records) {
      registerNamedIn(record.target);
      record.addedNodes.forEach(registerNamedIn);
    }
  }).observe(document.documentElement, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: ["data-controller"],
  });
}

// The node and the elements in it that name controllers.
function elementsNaming(node) {
  if (node.nodeType !== Node.ELEMENT_NODE) return [];
  const inside = [...node.querySelectorAll("[data-controller]")];
  return node.matches("[data-controller]") ? [node, ...inside] : inside;
}
