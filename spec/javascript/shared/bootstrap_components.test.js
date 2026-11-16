// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";

import { Dropdown, Modal, Offcanvas, Popover, Tooltip } from "bootstrap";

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

  it("closes an open dialog at once, without the events of closing it by hand", () => {
    document.body.style.overflow = "auto";
    const dialog = add(
      '<div class="modal fade"><div class="modal-dialog"></div></div>',
    );
    opened(Modal, dialog);
    expect(document.body.classList.contains("modal-open")).toBe(true);
    expect(document.body.style.overflow).toBe("hidden");
    const asked = vi.fn();
    dialog.addEventListener("hide.bs.modal", asked);

    disposeBootstrapComponents();

    expect(Modal.getInstance(dialog)).toBeNull();
    expect(asked).not.toHaveBeenCalled();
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
