import type { Application, ControllerConstructor } from "@hotwired/stimulus";
import { identifierForGlobKey } from "stimulus-vite-helpers";
import { reportFailure } from "./request_error";

// While any controller is downloading, <html> carries this attribute: browser
// specs wait for it to go before they use a controller loaded on demand.
const LOADING = "data-controllers-loading";

// Registers each controller of `loaders` (an import.meta.glob of controller
// files, not eager) the first time an element on the page names it: on the
// page as served, or added later by a Turbo visit or a Turbo Stream. A page
// downloads such a controller, and the large library it brings, only when it
// uses it. A controller is downloaded once. A download that fails (a network
// drop, or a tab open across a deploy asking for a file that is gone) is
// reported like any failed request, whose text asks the user to reload, and
// is tried again the next time an element naming the controller is added.
// The page stops watching once every controller is registered.
export function registerOnDemand(
  application: Application,
  loaders: Record<string, () => Promise<unknown>>,
) {
  const pending = new Map(
    Object.entries(loaders).map(([key, load]) => [
      identifierForGlobKey(key)!,
      load,
    ]),
  );
  const loading = new Set<string>();
  const observer = new MutationObserver((records) => {
    for (const record of records) {
      if (record.type === "attributes")
        registerNamedBy(record.target as HTMLElement | SVGElement);
      else record.addedNodes.forEach(registerNamedIn);
    }
  });

  const showLoading = () => {
    if (loading.size > 0) document.documentElement.setAttribute(LOADING, "");
    else document.documentElement.removeAttribute(LOADING);
  };

  const register = async (identifier: string) => {
    const load = pending.get(identifier);
    if (!load || loading.has(identifier)) return;
    loading.add(identifier);
    showLoading();
    try {
      application.register(
        identifier,
        ((await load()) as { default: ControllerConstructor }).default,
      );
      pending.delete(identifier);
      if (pending.size === 0) observer.disconnect();
    } catch (error) {
      reportFailure(error);
    } finally {
      loading.delete(identifier);
      showLoading();
    }
  };

  const registerNamedBy = (element: HTMLElement | SVGElement) =>
    element.dataset.controller?.split(/\s+/).forEach(register);

  const registerNamedIn = (node: Node) => {
    if (node.nodeType !== Node.ELEMENT_NODE) return;
    registerNamedBy(node as HTMLElement | SVGElement);
    (node as Element)
      .querySelectorAll<HTMLElement | SVGElement>("[data-controller]")
      .forEach(registerNamedBy);
  };

  if (pending.size === 0) return;
  observer.observe(document.documentElement, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: ["data-controller"],
  });
  registerNamedIn(document.documentElement);
}
