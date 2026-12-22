// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

const sortables = [];
vi.mock("sortablejs", () => ({
  default: { create: (el, options) => sortables.push({ el, options }) },
}));

// The test environment has no blob URLs or a settable files list.
const revoked = [];
globalThis.URL.createObjectURL = (file) => `blob:${file.name}`;
globalThis.URL.revokeObjectURL = (url) => revoked.push(url);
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

const file = (name, type = "image/png") => new File(["x"], name, { type });

function setup(
  html,
  { inputAttrs = 'data-file-upload-prefix="repo[photos]"' } = {},
) {
  document.body.innerHTML = `
    <div class="file-upload-drop-zone" id="zone">
      <input type="file" id="in" data-file-upload-helper name="project[files][]"
             data-file-upload-preview-selector="#preview" ${inputAttrs}>
    </div>
    <div id="preview" ${html.attrs ?? ""}>${html.items ?? ""}</div>`;
  document.dispatchEvent(new Event("turbo:load"));
  return {
    input: document.getElementById("in"),
    preview: document.getElementById("preview"),
    zone: document.getElementById("zone"),
  };
}

const choose = (input, files) => {
  input.files = files;
  input.dispatchEvent(new Event("change"));
};
const items = (preview) => [
  ...preview.querySelectorAll(".file-upload-item-preview"),
];

await import("../../app/javascript/src/file_upload.js");

beforeEach(() => {
  sortables.length = 0;
  revoked.length = 0;
  vi.spyOn(console, "warn").mockImplementation(() => {});
});

describe("choosing files", () => {
  it("previews each file with its name and a hidden file field", () => {
    const { input, preview } = setup({});
    choose(input, [file("a.png"), file("b.png")]);

    const rows = items(preview);
    expect(rows).toHaveLength(2);
    expect(rows[0].querySelector("span").textContent).toBe("a.png");
    expect(rows[0].querySelector("img").src).toBe("blob:a.png");
    // The file name beside the thumbnail names it, so the image is decorative.
    expect(rows[0].querySelector("img").getAttribute("alt")).toBe("");
    const field = rows[0].querySelector("input[type=file]");
    expect(field.hidden).toBe(true);
    expect(field.name).toBe("repo[photos][]");
    expect(field.files).toHaveLength(1);
  });

  it("takes the field prefix from the name and stops carrying the name itself", () => {
    const { input, preview } = setup({}, { inputAttrs: "" });
    expect(input.hasAttribute("name")).toBe(false);
    choose(input, [file("a.png")]);
    expect(items(preview)[0].querySelector("input[type=file]").name).toBe(
      "project[files][]",
    );
  });

  it("names the field with an index and suffix for nested attributes", () => {
    const { input, preview } = setup(
      {},
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos_attributes]" data-file-upload-suffix="image"',
      },
    );
    choose(input, [file("a.png")]);
    expect(items(preview)[0].querySelector("input[type=file]").name).toMatch(
      /^repo\[photos_attributes\]\[\d+\]\[image\]$/,
    );
  });

  it.each([
    ["photos_attributes", "image"],
    ["repo_files_attributes", "file"],
  ])("assumes the %s suffix is %s", (prefix, suffix) => {
    const { input, preview } = setup(
      {},
      { inputAttrs: `data-file-upload-prefix="repo[${prefix}]"` },
    );
    choose(input, [file("a.png")]);
    expect(items(preview)[0].querySelector("input[type=file]").name).toMatch(
      new RegExp(`\\[${suffix}\\]$`),
    );
  });

  it("stops adding files at the limit, counting those already there", () => {
    const { input, preview } = setup(
      {},
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos]" data-file-upload-limit="2"',
      },
    );
    choose(input, [file("a.png"), file("b.png"), file("c.png")]);
    expect(
      items(preview).map((r) => r.querySelector("span").textContent),
    ).toEqual(["a.png", "b.png"]);
    choose(input, [file("d.png")]);
    expect(items(preview)).toHaveLength(2);
  });

  it("removes a new file when its Delete button is clicked", () => {
    const { input, preview } = setup({});
    choose(input, [file("a.png"), file("b.png")]);
    items(preview)[0].querySelector(".file-upload-item-delete").click();
    expect(items(preview)).toHaveLength(1);
  });

  it("replaces a thumbnail that cannot load and frees its blob URL", () => {
    const { input, preview } = setup({});
    choose(input, [file("a.png")]);
    const img = preview.querySelector("img");
    img.dispatchEvent(new Event("error"));
    expect(revoked).toEqual(["blob:a.png"]);
    expect(preview.querySelector(".file-upload-preview-failed")).not.toBeNull();
    expect(preview.querySelector("img")).toBeNull();
  });

  it("frees the blob URL once the thumbnail has loaded", () => {
    const { input, preview } = setup({});
    choose(input, [file("a.png")]);
    preview.querySelector("img").dispatchEvent(new Event("load"));
    expect(revoked).toEqual(["blob:a.png"]);
  });
});

describe("existing items", () => {
  const existing = (n) => `
    <div class="file-upload-item-preview" id="old${n}">
      <input type="hidden" data-file-upload-position value="9">
      <input type="hidden" data-file-upload-hidden-destroy value="false">
      <button type="button" data-file-upload-item-delete></button>
    </div>`;

  it("hides a server rendered item and marks it for removal", () => {
    const { preview } = setup({ items: existing(1) });
    preview.querySelector("[data-file-upload-item-delete]").click();
    expect(preview.querySelector("#old1").hidden).toBe(true);
    expect(
      preview.querySelector("[data-file-upload-hidden-destroy]").value,
    ).toBe("true");
  });

  it("ignores an item without a delete control", () => {
    const { preview } = setup({
      items: '<div class="file-upload-item-preview"></div>',
    });
    expect(items(preview)).toHaveLength(1);
  });
});

describe("sortable gallery", () => {
  const attrs = { attrs: "data-file-upload-sortable" };

  it("numbers items in order and adds drag handles to existing ones", () => {
    const { input, preview } = setup(
      {
        ...attrs,
        items: `<div class="file-upload-item-preview" id="old1">
                <input type="hidden" data-file-upload-position value="5"></div>`,
      },
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos_attributes]" data-file-upload-suffix="image"',
      },
    );

    expect(
      preview.querySelector("#old1 .file-upload-drag-handle"),
    ).not.toBeNull();
    expect(sortables).toHaveLength(1);

    choose(input, [file("a.png"), file("b.png")]);
    const positions = [
      ...preview.querySelectorAll("[data-file-upload-position]"),
    ].map((p) => p.value);
    expect(positions).toEqual(["0", "1", "2"]);
  });

  it("renumbers after a delete and after a drag", () => {
    const { input, preview } = setup(attrs, {
      inputAttrs:
        'data-file-upload-prefix="repo[photos_attributes]" data-file-upload-suffix="image"',
    });
    choose(input, [file("a.png"), file("b.png"), file("c.png")]);
    items(preview)[0].querySelector(".file-upload-item-delete").click();

    const positions = () =>
      [...preview.querySelectorAll("[data-file-upload-position]")].map(
        (p) => p.value,
      );
    expect(positions()).toEqual(["0", "1"]);

    preview.append(items(preview)[0]);
    sortables[0].options.onEnd();
    expect(positions()).toEqual(["0", "1"]);
  });

  it("renumbers when an existing item is marked for removal", () => {
    const row = (n, p) => `<div class="file-upload-item-preview">
      <input type="hidden" data-file-upload-position value="${p}">
      <input type="hidden" data-file-upload-hidden-destroy value="false">
      <button type="button" data-file-upload-item-delete id="d${n}"></button></div>`;
    const { preview } = setup({ ...attrs, items: row(1, 0) + row(2, 1) });
    document.getElementById("d1").click();
    const visible = items(preview).filter((r) => !r.hidden);
    expect(visible[0].querySelector("[data-file-upload-position]").value).toBe(
      "0",
    );
  });

  it("keeps the drag handle an existing item already has", () => {
    const { preview } = setup({
      ...attrs,
      items: `<div class="file-upload-item-preview" id="old1">
              <span class="file-upload-drag-handle" id="own"></span></div>`,
    });
    const handles = preview.querySelectorAll("#old1 .file-upload-drag-handle");
    expect(handles).toHaveLength(1);
    expect(handles[0].id).toBe("own");
  });

  it("gives a new sortable item a drag handle before its thumbnail", () => {
    const { input, preview } = setup(attrs);
    choose(input, [file("a.png")]);
    const first = items(preview)[0].firstElementChild;
    expect(first.classList.contains("file-upload-drag-handle")).toBe(true);
    expect(first.title).toBe("Drag to reorder");
    expect(first.textContent).toBe("\u2630");
    expect(first.nextElementSibling.tagName).toBe("IMG");
  });

  it("gives an existing item the same drag handle at its start", () => {
    const { preview } = setup({
      ...attrs,
      items: `<div class="file-upload-item-preview" id="old1"><b id="inner"></b></div>`,
    });
    const first = preview.querySelector("#old1").firstElementChild;
    expect(first.classList.contains("file-upload-drag-handle")).toBe(true);
    expect(first.title).toBe("Drag to reorder");
    expect(first.textContent).toBe("\u2630");
  });

  it("creates the sortable list with these options", () => {
    const { preview } = setup(attrs);
    const { onEnd, ...options } = sortables[0].options;
    expect(options).toEqual({
      animation: 150,
      handle: ".file-upload-drag-handle",
      ghostClass: "file-upload-dragging",
      chosenClass: "file-upload-chosen",
      dragClass: "file-upload-drag",
      filter: "[hidden]",
      preventOnFilter: false,
    });
    expect(typeof onEnd).toBe("function");
    expect(sortables[0].el).toBe(preview);
  });

  it("numbers a new nested item's position field and leaves hidden items out", () => {
    const { input, preview } = setup(
      {
        ...attrs,
        items: `<div class="file-upload-item-preview" hidden>
                <input type="hidden" data-file-upload-position value="4"></div>`,
      },
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos_attributes]" data-file-upload-suffix="image"',
      },
    );
    choose(input, [file("a.png")]);
    const pos = items(preview)[1].querySelector("input[type=hidden]");
    expect(pos.name).toMatch(/^repo\[photos_attributes\]\[\d+\]\[position\]$/);
    expect(pos.value).toBe("0");
    const fileField = items(preview)[1].querySelector("input[type=file]");
    expect(pos.name.replace("[position]", "")).toBe(
      fileField.name.replace("[image]", ""),
    );
    expect(
      items(preview)[0].querySelector("[data-file-upload-position]").value,
    ).toBe("4");
  });

  it("gives a sortable item without a nested suffix no position field", () => {
    const { input, preview } = setup(attrs);
    choose(input, [file("a.png")]);
    expect(
      preview.querySelector("input[type=hidden][name$='[position]']"),
    ).toBeNull();
  });
});

describe("the pane's words", () => {
  const attrs = `data-file-upload-sortable data-file-upload-delete-label="Supprimer"
                 data-file-upload-drag-label="Glisser pour réorganiser"`;

  it("labels new and existing items with the words the pane carries", () => {
    const { input, preview } = setup({
      attrs,
      items: `<div class="file-upload-item-preview"><span>old.png</span></div>`,
    });
    choose(input, [file("new.png")]);

    const handles = [...preview.querySelectorAll(".file-upload-drag-handle")];
    expect(handles.map((handle) => handle.title)).toEqual([
      "Glisser pour réorganiser",
      "Glisser pour réorganiser",
    ]);
    expect(preview.querySelector(".file-upload-item-delete").textContent).toBe(
      "Supprimer",
    );
  });
});

describe("drop zone", () => {
  const drag = (zone, type, { types = ["Files"], files = [] } = {}) => {
    const event = new Event(type, { cancelable: true });
    event.dataTransfer = { types, files, dropEffect: "" };
    zone.dispatchEvent(event);
    return event;
  };

  it("highlights while files are dragged over and clears on leave", () => {
    const { zone } = setup({});
    drag(zone, "dragenter");
    drag(zone, "dragenter");
    expect(zone.classList.contains("file-upload-drop-active")).toBe(true);
    drag(zone, "dragleave");
    expect(zone.classList.contains("file-upload-drop-active")).toBe(true);
    drag(zone, "dragleave");
    expect(zone.classList.contains("file-upload-drop-active")).toBe(false);
  });

  it("accepts a copy drop only for files", () => {
    const { zone } = setup({});
    const over = drag(zone, "dragover");
    expect(over.defaultPrevented).toBe(true);
    expect(over.dataTransfer.dropEffect).toBe("copy");

    const text = drag(zone, "dragover", { types: ["text/plain"] });
    expect(text.defaultPrevented).toBe(false);
    drag(zone, "dragenter", { types: ["text/plain"] });
    expect(zone.classList.contains("file-upload-drop-active")).toBe(false);
    drag(zone, "dragleave", { types: ["text/plain"] });
  });

  it("adds dropped files to the preview", () => {
    const { zone, preview } = setup({});
    drag(zone, "drop", { files: [file("a.png"), file("b.png")] });
    expect(items(preview)).toHaveLength(2);
    expect(zone.classList.contains("file-upload-drop-active")).toBe(false);
  });

  it("ignores a drop without files", () => {
    const { zone, preview } = setup({});
    const event = drag(zone, "drop", { types: [], files: [] });
    expect(event.defaultPrevented).toBe(false);
    expect(items(preview)).toHaveLength(0);
  });

  const names = (preview) =>
    items(preview).map((r) => r.querySelector("span").textContent);

  it("skips dropped files the input does not accept", () => {
    const { zone, preview, input } = setup(
      {},
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos]" accept="image/*,.pdf,application/zip"',
      },
    );
    expect(input.accept).toContain("image/*");
    drag(zone, "drop", {
      files: [
        file("a.png"),
        file("notes.txt", "text/plain"),
        file("doc.PDF", "application/pdf"),
        file("z.zip", "application/zip"),
      ],
    });
    expect(names(preview)).toEqual(["a.png", "doc.PDF", "z.zip"]);
  });

  it("stops dropped files at the limit", () => {
    const { zone, preview } = setup(
      {},
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos]" data-file-upload-limit="2"',
      },
    );
    drag(zone, "drop", {
      files: [file("a.png"), file("b.png"), file("c.png")],
    });
    expect(names(preview)).toEqual(["a.png", "b.png"]);
  });

  it("does not count a rejected dropped file towards the limit", () => {
    const { zone, preview } = setup(
      {},
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos]" data-file-upload-limit="2" accept="image/*"',
      },
    );
    drag(zone, "drop", {
      files: [file("a.png"), file("notes.txt", "text/plain"), file("c.png")],
    });
    expect(names(preview)).toEqual(["a.png", "c.png"]);
  });
});

describe("preview item markup", () => {
  it("builds the item as handle-less thumbnail, name, file field and Delete button", () => {
    const { input, preview } = setup({});
    choose(input, [file("a.png")]);
    const row = items(preview)[0];
    expect([...row.children].map((c) => c.tagName)).toEqual([
      "IMG",
      "SPAN",
      "INPUT",
      "BUTTON",
    ]);
    expect(row.querySelector("span").title).toBe("a.png");
    const button = row.querySelector("button");
    expect(button.textContent).toBe("Delete");
    expect(button.type).toBe("button");
    expect(button.classList.contains("file-upload-item-delete")).toBe(true);
  });

  it("gives every new item its own index", () => {
    const { input, preview } = setup(
      {},
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos_attributes]" data-file-upload-suffix="image"',
      },
    );
    choose(input, [file("a.png"), file("b.png")]);
    const [a, b] = items(preview).map(
      (r) => +r.querySelector("input[type=file]").name.match(/\[(\d+)\]/)[1],
    );
    expect(b).toBe(a + 1);
  });

  it("clears the chosen files from the input after previewing them", () => {
    const { input } = setup({});
    choose(input, [file("a.png")]);
    expect(input.value).toBe("");
  });

  it("cancels the Delete button's default action", () => {
    const { input, preview } = setup({});
    choose(input, [file("a.png")]);
    const click = new MouseEvent("click", { cancelable: true, bubbles: true });
    items(preview)[0].querySelector("button").dispatchEvent(click);
    expect(click.defaultPrevented).toBe(true);
  });

  it("keeps a dropped file from reaching outer drop handlers", () => {
    const { zone } = setup({});
    const outer = vi.fn();
    document.body.addEventListener("drop", outer);
    const event = new Event("drop", { cancelable: true, bubbles: true });
    event.dataTransfer = { types: ["Files"], files: [file("a.png")] };
    zone.dispatchEvent(event);
    expect(event.defaultPrevented).toBe(true);
    expect(outer).not.toHaveBeenCalled();
    document.body.removeEventListener("drop", outer);
  });

  it("counts files already shown towards the limit of a drop", () => {
    const { zone, preview } = setup(
      { items: '<div class="file-upload-item-preview"></div>' },
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos]" data-file-upload-limit="2"',
      },
    );
    const event = new Event("drop", { cancelable: true });
    event.dataTransfer = {
      types: ["Files"],
      files: [file("a.png"), file("b.png")],
    };
    zone.dispatchEvent(event);
    expect(items(preview)).toHaveLength(2);
  });

  it("does not count hidden items towards the limit", () => {
    const { input, preview } = setup(
      { items: '<div class="file-upload-item-preview" hidden></div>' },
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos]" data-file-upload-limit="1"',
      },
    );
    choose(input, [file("a.png")]);
    expect(items(preview)).toHaveLength(2);
  });

  it("clears the highlight when files are dropped after entering", () => {
    const { zone } = setup({});
    const enter = new Event("dragenter", { cancelable: true });
    enter.dataTransfer = { types: ["Files"], files: [] };
    zone.dispatchEvent(enter);
    expect(enter.defaultPrevented).toBe(true);
    const drop = new Event("drop", { cancelable: true });
    drop.dataTransfer = { types: ["Files"], files: [file("a.png")] };
    zone.dispatchEvent(drop);
    expect(zone.classList.contains("file-upload-drop-active")).toBe(false);
    // the count was reset, so one more enter highlights and one leave clears
    zone.dispatchEvent(enter);
    const leave = new Event("dragleave");
    leave.dataTransfer = { types: ["Files"], files: [] };
    zone.dispatchEvent(leave);
    expect(zone.classList.contains("file-upload-drop-active")).toBe(false);
  });

  it("does not count leaves below zero", () => {
    const { zone } = setup({});
    const fire = (type) => {
      const e = new Event(type, { cancelable: true });
      e.dataTransfer = { types: ["Files"], files: [] };
      zone.dispatchEvent(e);
    };
    fire("dragleave");
    fire("dragleave");
    fire("dragenter");
    fire("dragenter");
    // the count stopped at zero, so two enters need two leaves
    fire("dragleave");
    expect(zone.classList.contains("file-upload-drop-active")).toBe(true);
    fire("dragleave");
    expect(zone.classList.contains("file-upload-drop-active")).toBe(false);
  });
});

describe("setup problems", () => {
  it("warns when no prefix can be found", () => {
    document.body.innerHTML = `<input type="file" data-file-upload-helper data-file-upload-preview-selector="#p"><div id="p"></div>`;
    document.dispatchEvent(new Event("turbo:load"));
    expect(console.warn).toHaveBeenCalledWith(
      "file_upload: data-file-upload-prefix is required on",
      expect.anything(),
    );
  });

  it("warns when the preview pane is missing", () => {
    document.body.innerHTML = `<input type="file" data-file-upload-helper data-file-upload-prefix="x" data-file-upload-preview-selector="#nope">`;
    document.dispatchEvent(new Event("turbo:load"));
    expect(console.warn).toHaveBeenCalledWith(
      "file_upload: preview pane not found for selector #nope",
    );
  });

  it("sets an input up only once", () => {
    const { input, preview } = setup({});
    document.dispatchEvent(new Event("turbo:load"));
    choose(input, [file("a.png")]);
    expect(items(preview)).toHaveLength(1);
  });
});

describe("setting up an input", () => {
  const fieldName = (preview) =>
    items(preview)[0].querySelector("input[type=file]").name;

  it("prefers the prefix attribute over the input's name", () => {
    const { input, preview } = setup(
      {},
      { inputAttrs: 'data-file-upload-prefix="repo[photos]"' },
    );
    expect(input.dataset.fileUploadPrefix).toBe("repo[photos]");
    expect(input.hasAttribute("name")).toBe(false);
    choose(input, [file("a.png")]);
    expect(fieldName(preview)).toBe("repo[photos][]");
  });

  it("stores the prefix it took from the name on the input", () => {
    const { input } = setup({}, { inputAttrs: "" });
    expect(input.dataset.fileUploadPrefix).toBe("project[files]");
  });

  it("uses a name without brackets as the prefix as it is", () => {
    document.body.innerHTML = `
      <input type="file" id="in" data-file-upload-helper name="attachment"
             data-file-upload-preview-selector="#preview">
      <div id="preview"></div>`;
    document.dispatchEvent(new Event("turbo:load"));
    const input = document.getElementById("in");
    const preview = document.getElementById("preview");
    expect(input.dataset.fileUploadPrefix).toBe("attachment");
    choose(input, [file("a.png")]);
    expect(fieldName(preview)).toBe("attachment[]");
  });

  it("infers the nested suffix from a prefix taken from the name", () => {
    document.body.innerHTML = `
      <input type="file" id="in" data-file-upload-helper name="repository[photos_attributes][]"
             data-file-upload-preview-selector="#preview">
      <div id="preview"></div>`;
    document.dispatchEvent(new Event("turbo:load"));
    const input = document.getElementById("in");
    expect(input.dataset.fileUploadSuffix).toBe("image");
    choose(input, [file("a.png")]);
    expect(fieldName(document.getElementById("preview"))).toMatch(
      /^repository\[photos_attributes\]\[\d+\]\[image\]$/,
    );
  });

  it("keeps a suffix that is given, even on a photos prefix", () => {
    const { input } = setup(
      {},
      {
        inputAttrs:
          'data-file-upload-prefix="repo[photos_attributes]" data-file-upload-suffix="picture"',
      },
    );
    expect(input.dataset.fileUploadSuffix).toBe("picture");
  });

  it("sets no suffix for any other prefix", () => {
    const { input } = setup({});
    expect(input.dataset.fileUploadSuffix).toBeUndefined();
  });

  it("marks the input as set up", () => {
    const { input } = setup({});
    expect(input.dataset.fileUploadInitialized).toBe("true");
  });

  it("leaves the name, and does not try again, when no prefix can be found", () => {
    document.body.innerHTML = `<input type="file" id="in" data-file-upload-helper data-file-upload-preview-selector="#p"><div id="p"></div>`;
    document.dispatchEvent(new Event("turbo:load"));
    const input = document.getElementById("in");
    expect(input.dataset.fileUploadInitialized).toBe("true");
    expect(input.dataset.fileUploadPrefix).toBeUndefined();
    document.dispatchEvent(new Event("turbo:load"));
    expect(console.warn).toHaveBeenCalledTimes(1);
  });

  it("leaves the input a plain named file field when the preview pane is missing", () => {
    document.body.innerHTML = `<div class="file-upload-drop-zone" id="zone"><input type="file" id="in" data-file-upload-helper name="a[b][]" data-file-upload-preview-selector="#nope"></div>`;
    document.dispatchEvent(new Event("turbo:load"));
    const input = document.getElementById("in");
    expect(input.getAttribute("name")).toBe("a[b][]");
    expect(input.dataset.fileUploadPrefix).toBeUndefined();
    expect(input.dataset.fileUploadInitialized).toBe("true");
    // choosing a file keeps it on the input for the form to submit
    expect(() => choose(input, [file("a.png")])).not.toThrow();
    expect(input.files).toHaveLength(1);
    // the drop zone is not wired up
    const event = new Event("dragenter", { cancelable: true });
    event.dataTransfer = { types: ["Files"], files: [] };
    document.getElementById("zone").dispatchEvent(event);
    expect(event.defaultPrevented).toBe(false);
  });

  it("sets up every helper input on the page", () => {
    document.body.innerHTML = `
      <input type="file" id="one" data-file-upload-helper name="a[]" data-file-upload-preview-selector="#p1">
      <input type="file" id="two" data-file-upload-helper name="b[]" data-file-upload-preview-selector="#p2">
      <input type="file" id="plain" name="c[]">
      <div id="p1"></div><div id="p2"></div>`;
    document.dispatchEvent(new Event("turbo:load"));
    expect(document.getElementById("one").dataset.fileUploadPrefix).toBe("a");
    expect(document.getElementById("two").dataset.fileUploadPrefix).toBe("b");
    expect(document.getElementById("plain").getAttribute("name")).toBe("c[]");
  });

  it("works without a drop zone around the input", () => {
    document.body.innerHTML = `
      <input type="file" id="in" data-file-upload-helper name="a[]" data-file-upload-preview-selector="#preview">
      <div id="preview"></div>`;
    document.dispatchEvent(new Event("turbo:load"));
    const input = document.getElementById("in");
    choose(input, [file("a.png")]);
    expect(items(document.getElementById("preview"))).toHaveLength(1);
  });

  it("does not make an unsortable pane sortable or renumber it", () => {
    const { preview } = setup({
      items: `<div class="file-upload-item-preview">
        <input type="hidden" data-file-upload-position value="9">
        <input type="hidden" data-file-upload-hidden-destroy value="false">
        <button type="button" data-file-upload-item-delete id="d"></button></div>`,
    });
    expect(sortables).toHaveLength(0);
    expect(preview.querySelector(".file-upload-drag-handle")).toBeNull();
    document.getElementById("d").click();
    expect(preview.querySelector("[data-file-upload-position]").value).toBe(
      "9",
    );
  });

  it("numbers existing sortable items as soon as it is set up", () => {
    const row = (p) => `<div class="file-upload-item-preview">
      <input type="hidden" data-file-upload-position value="${p}"></div>`;
    const { preview } = setup({
      attrs: "data-file-upload-sortable",
      items: row(7) + row(3),
    });
    expect(
      [...preview.querySelectorAll("[data-file-upload-position]")].map(
        (p) => p.value,
      ),
    ).toEqual(["0", "1"]);
    expect(sortables[0].el).toBe(preview);
  });

  it.each([
    [
      "a delete button without a removal field",
      '<button type="button" data-file-upload-item-delete id="d"></button>',
    ],
    [
      "a removal field without a delete button",
      '<input type="hidden" data-file-upload-hidden-destroy value="false"><button type="button" id="d"></button>',
    ],
  ])("does not hide an existing item with %s", (_label, inner) => {
    const { preview } = setup({
      items: `<div class="file-upload-item-preview" id="old">${inner}</div>`,
    });
    document.getElementById("d").click();
    expect(preview.querySelector("#old").hidden).toBe(false);
  });
});
