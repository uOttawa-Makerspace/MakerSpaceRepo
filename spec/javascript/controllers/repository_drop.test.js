// @vitest-environment happy-dom
import { afterEach, describe, expect, it } from "vitest";
import { Application } from "@hotwired/stimulus";
import RepositoryDrop from "../../../app/javascript/controllers/repository_drop_controller.js";

// The test environment has no settable files list.
globalThis.DataTransfer = class {
  constructor() {
    this.files = [];
    this.items = { add: (file) => this.files.push(file) };
  }
};
Object.defineProperty(HTMLInputElement.prototype, "files", {
  configurable: true,
  get() {
    return this._files ?? [];
  },
  set(value) {
    this._files = value;
  },
});

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const file = (name, type) => new File(["x"], name, { type });

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
});

async function mount() {
  document.body.innerHTML = `
    <form id="form" data-controller="repository-drop"
          data-action="dragover->repository-drop#allow drop->repository-drop#drop">
      <p id="hint" hidden data-repository-drop-target="hint">Drop here</p>
      <label id="title">Title</label>
      <input type="file" id="files" data-repository-drop-target="files">
      <input type="file" id="photos" accept="image/jpeg,image/png" data-repository-drop-target="photos">
    </form>`;
  application = Application.start();
  application.register("repository-drop", RepositoryDrop);
  await settle();
  const received = { files: [], photos: [] };
  ["files", "photos"].forEach((id) => {
    document.getElementById(id).addEventListener("change", (event) => {
      received[id].push(...event.currentTarget.files);
    });
  });
  return received;
}

function dragEvent(type, files, { types = ["Files"] } = {}) {
  const event = new Event(type, { bubbles: true, cancelable: true });
  Object.defineProperty(event, "dataTransfer", { value: { types, files } });
  return event;
}

function dropOn(id, files, options) {
  const event = dragEvent("drop", files, options);
  document.getElementById(id).dispatchEvent(event);
  return event;
}

const hint = () => document.getElementById("hint");

describe("repository-drop", () => {
  it("lets files be dropped anywhere on the form", async () => {
    await mount();
    const event = dragEvent("dragover", []);
    document.getElementById("title").dispatchEvent(event);
    expect(event.defaultPrevented).toBe(true);
  });

  it("leaves a drag without files to the browser", async () => {
    await mount();
    const over = dragEvent("dragover", [], { types: ["text/plain"] });
    document.getElementById("title").dispatchEvent(over);
    expect(over.defaultPrevented).toBe(false);
    expect(
      dropOn("title", [], { types: ["text/plain"] }).defaultPrevented,
    ).toBe(false);
  });

  it("takes a drop of files whose list the browser does not give, and hands nothing over", async () => {
    const received = await mount();
    const event = dropOn("title", undefined);
    expect(event.defaultPrevented).toBe(true);
    expect(received).toEqual({ files: [], photos: [] });
    expect(hint().hidden).toBe(true);
  });

  it("hands gallery images to the photos uploader", async () => {
    const received = await mount();
    const png = file("a.png", "image/png");
    const event = dropOn("title", [png]);
    expect(event.defaultPrevented).toBe(true);
    expect(received.photos).toEqual([png]);
    expect(received.files).toEqual([]);
    expect(hint().hidden).toBe(true);
  });

  it("hands files that are not images to the files uploader", async () => {
    const received = await mount();
    const pdf = file("a.pdf", "application/pdf");
    dropOn("title", [pdf]);
    expect(received.files).toEqual([pdf]);
    expect(received.photos).toEqual([]);
  });

  it("keeps out a mix of images and other files, or an image the gallery refuses, and shows the hint", async () => {
    const received = await mount();
    const mixed = dropOn("title", [
      file("a.png", "image/png"),
      file("a.pdf", "application/pdf"),
    ]);
    expect(mixed.defaultPrevented).toBe(true);
    expect(hint().hidden).toBe(false);
    dropOn("title", [file("a.webp", "image/webp")]);
    expect(received).toEqual({ files: [], photos: [] });
    expect(hint().hidden).toBe(false);
  });

  it("hides the hint again once a drop is taken", async () => {
    await mount();
    dropOn("title", [file("a.webp", "image/webp")]);
    dropOn("title", [file("a.pdf", "application/pdf")]);
    expect(hint().hidden).toBe(true);
  });

  it("leaves a drop that something inside the form already took", async () => {
    const received = await mount();
    document
      .getElementById("title")
      .addEventListener("drop", (event) => event.preventDefault());
    dropOn("title", [file("a.pdf", "application/pdf")]);
    expect(received).toEqual({ files: [], photos: [] });
  });

  it("stops a drop with no files from opening anything", async () => {
    const received = await mount();
    expect(dropOn("title", []).defaultPrevented).toBe(true);
    expect(received).toEqual({ files: [], photos: [] });
  });
});
