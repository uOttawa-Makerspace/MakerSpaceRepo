// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";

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

const { disposeBootstrapComponents } =
  await import("../../../app/javascript/src/bootstrap_components.js");

afterEach(() => {
  vi.useRealTimers();
  document.body.replaceChildren();
  document.body.className = "";
  document.body.removeAttribute("style");
});

const add = (html) => {
  const template = document.createElement("template");
  template.innerHTML = html.trim();
  const element = template.content.firstElementChild;
  document.body.append(element);
  return element;
};

// Opens a fading dialog or side panel and lets its transitions end.
const opened = (Component, element) => {
  vi.useFakeTimers();
  const component = Component.getOrCreateInstance(element);
  component.show();
  vi.runAllTimers();
  return component;
};

describe("disposeBootstrapComponents", () => {
  it("disposes the page's hints and leaves elements without one alone", () => {
    const tip = add('<i data-bs-toggle="tooltip" title="t"></i>');
    const pop = add('<i data-bs-toggle="popover" data-bs-content="p"></i>');
    const bare = add('<i data-bs-toggle="tooltip" title="b"></i>');
    new Tooltip(tip);
    new Popover(pop);
    disposeBootstrapComponents();
    expect(Tooltip.getInstance(tip)).toBeNull();
    expect(Popover.getInstance(pop)).toBeNull();
    expect(Tooltip.getInstance(bare)).toBeNull();
  });

  it("closes an open menu and disposes it", () => {
    const menu = add(`
      <div class="dropdown">
        <button data-bs-toggle="dropdown" aria-expanded="false">m</button>
        <div class="dropdown-menu"><a class="dropdown-item">i</a></div>
      </div>`);
    const toggle = menu.querySelector("button");
    Dropdown.getOrCreateInstance(toggle).show();
    expect(menu.querySelector(".dropdown-menu.show")).not.toBeNull();
    disposeBootstrapComponents();
    expect(Dropdown.getInstance(toggle)).toBeNull();
    expect(menu.querySelector(".show")).toBeNull();
    expect(toggle.getAttribute("aria-expanded")).toBe("false");
  });

  it("closes an open dialog at once, without asking, and says it is hidden", () => {
    document.body.style.overflow = "auto";
    const dialog = add(
      '<div class="modal fade"><div class="modal-dialog"></div></div>',
    );
    opened(Modal, dialog);
    expect(document.body.classList.contains("modal-open")).toBe(true);
    expect(document.body.style.overflow).toBe("hidden");
    const asked = vi.fn();
    dialog.addEventListener("hide.bs.modal", asked);
    const hidden = vi.fn();
    document.addEventListener("hidden.bs.modal", hidden, { once: true });

    disposeBootstrapComponents();

    expect(Modal.getInstance(dialog)).toBeNull();
    expect(asked).not.toHaveBeenCalled();
    expect(hidden).toHaveBeenCalledTimes(1);
    expect(document.querySelector(".modal-backdrop")).toBeNull();
    expect(dialog.classList.contains("show")).toBe(false);
    expect(dialog.style.display).toBe("none");
    expect(dialog.getAttribute("aria-hidden")).toBe("true");
    expect(dialog.hasAttribute("aria-modal")).toBe(false);
    expect(dialog.hasAttribute("role")).toBe(false);
    expect(document.body.classList.contains("modal-open")).toBe(false);
    expect(document.body.style.overflow).toBe("auto");
  });

  it("ends a dialog still fading in, so nothing of it runs after the dispose", () => {
    vi.useFakeTimers();
    const dialog = add(
      '<div class="modal fade"><div class="modal-dialog"></div></div>',
    );
    const shown = vi.fn();
    dialog.addEventListener("shown.bs.modal", shown);
    Modal.getOrCreateInstance(dialog).show();
    disposeBootstrapComponents();
    expect(() => vi.runAllTimers()).not.toThrow();
    expect(shown).toHaveBeenCalledTimes(1);
    expect(Modal.getInstance(dialog)).toBeNull();
    expect(document.querySelector(".modal-backdrop")).toBeNull();
    expect(dialog.classList.contains("show")).toBe(false);
    expect(document.body.classList.contains("modal-open")).toBe(false);
    expect(document.body.style.overflow).toBe("");
  });

  it("ends a dialog still fading out, keeping the page's own styles", () => {
    document.body.style.overflow = "auto";
    const dialog = add(
      '<div class="modal fade"><div class="modal-dialog"></div></div>',
    );
    const hidden = vi.fn();
    dialog.addEventListener("hidden.bs.modal", hidden);
    opened(Modal, dialog).hide();
    disposeBootstrapComponents();
    expect(() => vi.runAllTimers()).not.toThrow();
    expect(hidden).toHaveBeenCalledTimes(1);
    expect(Modal.getInstance(dialog)).toBeNull();
    expect(document.querySelector(".modal-backdrop")).toBeNull();
    expect(document.body.classList.contains("modal-open")).toBe(false);
    expect(document.body.style.overflow).toBe("auto");
  });

  it("ends a side panel still fading in", () => {
    vi.useFakeTimers();
    const panel = add('<div class="offcanvas offcanvas-start"></div>');
    Offcanvas.getOrCreateInstance(panel).show();
    disposeBootstrapComponents();
    expect(() => vi.runAllTimers()).not.toThrow();
    expect(panel.classList.contains("show")).toBe(false);
    expect(document.querySelector(".offcanvas-backdrop")).toBeNull();
    expect(document.body.style.overflow).toBe("");
  });

  it("closes an open side panel and lets the page scroll again", () => {
    const panel = add('<div class="offcanvas-lg offcanvas-end"></div>');
    opened(Offcanvas, panel);
    expect(document.body.style.overflow).toBe("hidden");
    disposeBootstrapComponents();
    expect(Offcanvas.getInstance(panel)).toBeNull();
    expect(document.querySelector(".offcanvas-backdrop")).toBeNull();
    expect(panel.classList.contains("show")).toBe(false);
    expect(panel.hasAttribute("aria-modal")).toBe(false);
    expect(panel.style.display).toBe("");
    expect(document.body.style.overflow).toBe("");
  });

  it("says nothing of a dialog that was not open", () => {
    const dialog = add(
      '<div class="modal"><div class="modal-dialog"></div></div>',
    );
    Modal.getOrCreateInstance(dialog);
    const hidden = vi.fn();
    dialog.addEventListener("hidden.bs.modal", hidden);
    disposeBootstrapComponents();
    expect(hidden).not.toHaveBeenCalled();
    expect(Modal.getInstance(dialog)).toBeNull();
  });

  it("disposes a collapse its dialog folds when hidden", () => {
    const dialog = add(
      '<div class="modal"><div class="modal-dialog"><div class="collapse show" id="c"></div></div></div>',
    );
    const folded = dialog.querySelector("#c");
    dialog.addEventListener("hidden.bs.modal", () =>
      new Collapse(folded, { toggle: false }).hide(),
    );
    opened(Modal, dialog);
    disposeBootstrapComponents();
    expect(() => vi.runAllTimers()).not.toThrow();
    expect(Collapse.getInstance(folded)).toBeNull();
    expect(folded.classList.contains("show")).toBe(false);
    expect(folded.classList.contains("collapsing")).toBe(false);
  });

  it("disposes an open collapse and keeps it open", () => {
    const panel = add('<div class="collapse show"></div>');
    new Collapse(panel, { toggle: false });
    disposeBootstrapComponents();
    expect(Collapse.getInstance(panel)).toBeNull();
    expect(panel.className).toBe("collapse show");
  });

  it("ends a collapse still opening, open", () => {
    vi.useFakeTimers();
    const panel = add('<div class="collapse"></div>');
    new Collapse(panel, { toggle: false }).show();
    disposeBootstrapComponents();
    expect(() => vi.runAllTimers()).not.toThrow();
    expect(Collapse.getInstance(panel)).toBeNull();
    expect(panel.className).toBe("collapse show");
  });

  it("disposes tabs and keeps the active tab and its pane shown", () => {
    vi.useFakeTimers();
    const tabs = add(`
      <div>
        <ul class="nav" role="tablist">
          <li><button id="a" data-bs-toggle="tab" data-bs-target="#pa">a</button></li>
          <li><button id="b" data-bs-toggle="tab" data-bs-target="#pb">b</button></li>
        </ul>
        <div class="tab-pane fade" id="pa"></div>
        <div class="tab-pane fade" id="pb"></div>
      </div>`);
    const b = tabs.querySelector("#b");
    Tab.getOrCreateInstance(b).show();
    disposeBootstrapComponents();
    expect(() => vi.runAllTimers()).not.toThrow();
    expect(Tab.getInstance(b)).toBeNull();
    expect(b.classList.contains("active")).toBe(true);
    expect(tabs.querySelector("#pb").className).toBe(
      "tab-pane fade active show",
    );
  });

  it("disposes a toast still showing", () => {
    vi.useFakeTimers();
    const toast = add('<div class="toast fade"></div>');
    Toast.getOrCreateInstance(toast).show();
    disposeBootstrapComponents();
    expect(() => vi.runAllTimers()).not.toThrow();
    expect(Toast.getInstance(toast)).toBeNull();
    expect(toast.classList.contains("show")).toBe(false);
  });

  it("hides a shown toast and says so, so a toast removed once hidden is removed", () => {
    vi.useFakeTimers();
    const toast = add('<div class="toast fade"></div>');
    toast.addEventListener("hidden.bs.toast", () => toast.remove());
    Toast.getOrCreateInstance(toast, { autohide: false }).show();
    vi.runAllTimers();
    expect(toast.classList.contains("show")).toBe(true);
    disposeBootstrapComponents();
    expect(toast.isConnected).toBe(false);
    expect(Toast.getInstance(toast)).toBeNull();
  });

  it("says nothing of a toast already hidden", () => {
    const toast = add('<div class="toast"></div>');
    Toast.getOrCreateInstance(toast);
    const hidden = vi.fn();
    toast.addEventListener("hidden.bs.toast", hidden);
    disposeBootstrapComponents();
    expect(hidden).not.toHaveBeenCalled();
    expect(Toast.getInstance(toast)).toBeNull();
  });

  it("stops a sliding carousel and keeps its slide", () => {
    vi.useFakeTimers();
    const carousel = add(`
      <div class="carousel slide">
        <div class="carousel-inner">
          <div class="carousel-item active" id="one"></div>
          <div class="carousel-item" id="two"></div>
        </div>
      </div>`);
    const component = Carousel.getOrCreateInstance(carousel, {
      interval: 100,
      ride: "carousel",
    });
    component.cycle();
    component.next();
    disposeBootstrapComponents();
    expect(() => vi.advanceTimersByTime(1000)).not.toThrow();
    expect(Carousel.getInstance(carousel)).toBeNull();
    expect(vi.getTimerCount()).toBe(0);
    expect(carousel.querySelector("#two").className).toBe(
      "carousel-item active",
    );
  });

  it("leaves the page's own styles alone when nothing was open", () => {
    document.body.style.overflow = "hidden";
    const dialog = add(
      '<div class="modal"><div class="modal-dialog"></div></div>',
    );
    Modal.getOrCreateInstance(dialog);
    const custom = add('<div class="modal show" style="display: block"></div>');
    disposeBootstrapComponents();
    expect(Modal.getInstance(dialog)).toBeNull();
    expect(document.body.style.overflow).toBe("hidden");
    expect(custom.classList.contains("show")).toBe(true);
    expect(custom.style.display).toBe("block");
  });

  it("can run twice", () => {
    const dialog = add(
      '<div class="modal"><div class="modal-dialog"></div></div>',
    );
    opened(Modal, dialog);
    disposeBootstrapComponents();
    expect(() => disposeBootstrapComponents()).not.toThrow();
  });
});
