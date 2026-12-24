// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

const start = vi.hoisted(() => vi.fn());
vi.mock("@rails/actiontext", () => ({}));
vi.mock("@rails/activestorage", () => ({ start }));

await import("../../app/javascript/src/direct_uploads.js");
// read at load time, before any example runs
const startedOnLoad = start.mock.calls.length;

const PAGE = `
<form>
  <input type="file" id="pkg">
  <input type="submit" id="send" value="Save">
  <button type="submit" id="btn">Create <b>it</b></button>
</form>
<input id="video"><label id="video-label"></label>
<input id="video-2"><label id="video-label-2"></label>`;

const fire = (target, type, detail) => {
  const event = new CustomEvent(type, {
    detail,
    bubbles: true,
    cancelable: true,
  });
  target.dispatchEvent(event);
  return event;
};
const $ = (id) => document.getElementById(id);

// The layout gives the texts, in the page's language, on the <html> element.
const TEXTS = {
  uploadUploading: "Uploading...",
  uploadSaving: "Saving...",
  uploadUploaded: "Uploaded! Saving...",
  uploadFailed: "%{file} could not be uploaded.",
  uploadTooBig: "%{file} is too big.",
  uploadImagesOnly: "Images only.",
  uploadImageTooBig: "Too big.",
  uploadNoImages: "No images here.",
};

const failure = (id, error = "x", name = "mod.zip") => ({
  id,
  file: { name },
  error,
});

beforeEach(() => {
  vi.spyOn(console, "error").mockImplementation(() => {});
  document.body.innerHTML = PAGE;
  Object.assign(document.documentElement.dataset, TEXTS);
});

it("starts Active Storage", () => {
  expect(startedOnLoad).toBe(1);
});

describe("pasting into the editor", () => {
  const editor = (address) => {
    const element = document.createElement("trix-editor");
    if (address) element.dataset.directUploadUrl = address;
    document.body.append(element);
    return element;
  };
  const accept = (file, address = "/uploads") => {
    const event = new Event("trix-file-accept", {
      bubbles: true,
      cancelable: true,
    });
    event.file = file;
    editor(address).dispatchEvent(event);
    return event;
  };

  beforeEach(() => vi.stubGlobal("alert", vi.fn()));

  it("allows an image", () => {
    const event = accept({ type: "image/png", size: 1000 });
    expect(event.defaultPrevented).toBe(false);
    expect(alert).not.toHaveBeenCalled();
  });

  it("refuses a file that is not an image", () => {
    const event = accept({ type: "application/pdf", size: 10 });
    expect(event.defaultPrevented).toBe(true);
    expect(alert).toHaveBeenCalledWith("Images only.");
  });

  it("refuses an image over 5MB", () => {
    const event = accept({ type: "image/png", size: 5 * 1024 * 1024 + 1 });
    expect(event.defaultPrevented).toBe(true);
    expect(alert).toHaveBeenCalledWith("Too big.");
  });

  it("refuses any file in an editor with no upload address", () => {
    for (const file of [
      { type: "image/png", size: 1000 },
      { type: "image/png", size: 5 * 1024 * 1024 + 1 },
      { type: "application/pdf", size: 10 },
    ]) {
      expect(accept(file, null).defaultPrevented).toBe(true);
    }
    expect(alert.mock.calls).toEqual([["No images here."]]);
  });

  it("tells each reason once for the files of one paste or drop, and again next time", async () => {
    const pdf = { type: "application/pdf", size: 10 };
    const big = { type: "image/png", size: 5 * 1024 * 1024 + 1 };
    for (const file of [pdf, big, pdf, big]) {
      expect(accept(file).defaultPrevented).toBe(true);
    }
    expect(alert.mock.calls).toEqual([["Images only."], ["Too big."]]);

    await Promise.resolve();
    accept(pdf);

    expect(alert).toHaveBeenCalledTimes(3);
  });

  it("takes a failed image out of the editor and says which it was", () => {
    const attachment = { file: { name: "a.png" }, remove: vi.fn() };
    const element = editor("/uploads");
    element.insertAdjacentHTML("beforebegin", '<button id="off" disabled>');

    const event = fire(element, "direct-upload:error", {
      attachment,
      error: "Status: 500",
    });

    expect(event.defaultPrevented).toBe(true);
    expect(attachment.remove).toHaveBeenCalled();
    expect(alert).toHaveBeenCalledWith("a.png could not be uploaded.");
    expect(console.error).toHaveBeenCalledWith("Status: 500");
    expect($("off").disabled).toBe(true);
  });

  it("logs the name of an attachment being uploaded", () => {
    const log = vi.spyOn(console, "log").mockImplementation(() => {});
    const add = (attachment) => {
      const event = new Event("trix-attachment-add");
      event.attachment = attachment;
      document.dispatchEvent(event);
    };
    add({ file: { name: "pic.png" } });
    expect(log).toHaveBeenCalledWith("Uploading:", "pic.png");
    log.mockClear();
    add({});
    expect(log).not.toHaveBeenCalled();
  });
});

describe("direct upload progress", () => {
  const init = () =>
    fire($("pkg"), "direct-upload:initialize", {
      id: 7,
      file: { name: "mod.zip" },
    });

  it("shows a progress bar and disables the submit buttons", () => {
    init();
    expect($("direct-upload-7")).not.toBeNull();
    expect($("direct-upload-7").textContent).toContain("mod.zip");
    expect($("pkg").nextElementSibling.id).toBe("direct-upload-7");
    expect($("send").disabled).toBe(true);
    expect($("btn").disabled).toBe(true);
    expect($("btn").textContent).toBe(" Uploading...");
    expect($("btn").querySelector("i.fa-spinner")).not.toBeNull();
    expect($("send").value).toBe("Uploading...");
    expect($("video").classList.contains("d-none")).toBe(true);
    expect($("video-label-2").classList.contains("d-none")).toBe(true);
  });

  it("works outside a form and without the video fields", () => {
    document.body.innerHTML = '<input type="file" id="pkg">';
    init();
    expect($("direct-upload-7")).not.toBeNull();
  });

  it("clears the pending state when the upload starts", () => {
    init();
    $("direct-upload-7").classList.add("direct-upload--pending");
    fire($("pkg"), "direct-upload:start", { id: 7 });
    expect(
      $("direct-upload-7").classList.contains("direct-upload--pending"),
    ).toBe(false);
    fire($("pkg"), "direct-upload:start", { id: 99 });
  });

  it("updates the bar and the rounded percentage", () => {
    init();
    fire($("pkg"), "direct-upload:progress", { id: 7, progress: 41.6 });
    expect($("direct-upload-progress-7").style.width).toBe("41.6%");
    expect($("direct-upload-percent-7").textContent).toBe("42%");
    fire($("pkg"), "direct-upload:progress", { id: 99, progress: 5 });
  });

  it("turns the bar green and says it is saving when the upload ends", () => {
    init();
    fire($("pkg"), "direct-upload:end", { id: 7 });
    expect($("direct-upload-progress-7").classList.contains("bg-success")).toBe(
      true,
    );
    expect(
      $("direct-upload-progress-7").classList.contains("progress-bar-animated"),
    ).toBe(false);
    expect($("direct-upload-percent-7").textContent).toBe(
      "Uploaded! Saving...",
    );
    expect($("btn").textContent).toBe(" Saving...");
    expect($("send").value).toBe("Saving...");
  });

  it("keeps the buttons' own labels when a failed upload then ends", () => {
    init();
    fire($("pkg"), "direct-upload:error", failure(7, "Network down"));
    fire($("pkg"), "direct-upload:end", { id: 7 });
    expect($("send").value).toBe("Save");
    expect($("btn").innerHTML).toBe("Create <b>it</b>");
    expect($("send").disabled).toBe(false);
    expect($("btn").disabled).toBe(false);
  });

  it("gives back the own labels after a failure with several files, and again on a new try", () => {
    for (const attempt of [1, 2]) {
      fire($("pkg"), "direct-upload:initialize", {
        id: attempt * 10,
        file: { name: "a.zip" },
      });
      fire($("pkg"), "direct-upload:initialize", {
        id: attempt * 10 + 1,
        file: { name: "b.zip" },
      });
      expect($("send").value).toBe("Uploading...");
      fire($("pkg"), "direct-upload:error", failure(attempt * 10));
      expect($("send").value).toBe("Save");
      expect($("btn").innerHTML).toBe("Create <b>it</b>");
    }
  });

  it("says uploading again when the next of several files starts", () => {
    const upload = { file: { name: "a.stl" } };
    fire($("pkg"), "direct-upload:initialize", { id: 1, ...upload });
    fire($("pkg"), "direct-upload:initialize", { id: 2, ...upload });
    fire($("pkg"), "direct-upload:start", { id: 1 });
    fire($("pkg"), "direct-upload:end", { id: 1 });
    expect($("send").value).toBe("Saving...");

    fire($("pkg"), "direct-upload:start", { id: 2 });

    expect($("send").value).toBe("Uploading...");
    expect($("btn").textContent.trim()).toBe("Uploading...");
  });

  it("gives the buttons their own labels back when the form's send ends", () => {
    const form = document.querySelector("form");
    fire(form, "turbo:submit-end", { success: true });
    expect($("send").value).toBe("Save");

    fire($("pkg"), "direct-upload:initialize", {
      id: 1,
      file: { name: "a.stl" },
    });
    fire($("pkg"), "direct-upload:end", { id: 1 });
    expect($("send").value).toBe("Saving...");
    fire(form, "turbo:submit-end", { success: false });

    expect($("send").value).toBe("Save");
    expect($("btn").innerHTML).toBe("Create <b>it</b>");
  });

  it("words every state with the page's texts", () => {
    Object.assign(document.documentElement.dataset, {
      uploadUploading: "Téléversement...",
      uploadSaving: "Enregistrement...",
      uploadUploaded: "Téléversé! Enregistrement...",
      uploadFailed: "Impossible de téléverser %{file}.",
    });
    init();
    expect($("send").value).toBe("Téléversement...");
    fire($("pkg"), "direct-upload:end", { id: 7 });
    expect($("send").value).toBe("Enregistrement...");
    expect($("direct-upload-percent-7").textContent).toBe(
      "Téléversé! Enregistrement...",
    );
    init();
    fire($("pkg"), "direct-upload:error", failure(7, "x", "$& <b>.zip"));
    expect($("direct-upload-7").textContent).toBe(
      " Impossible de téléverser $& <b>.zip.",
    );
  });

  it("ends cleanly for an unknown upload and a page without a form", () => {
    document.body.innerHTML = '<input type="file" id="pkg">';
    fire($("pkg"), "direct-upload:end", { id: 1 });
  });

  it("reports a failure and restores the buttons", () => {
    init();
    const event = fire(
      $("pkg"),
      "direct-upload:error",
      failure(7, "Network down"),
    );
    expect(event.defaultPrevented).toBe(true);
    expect($("direct-upload-7").classList.contains("border-danger")).toBe(true);
    expect($("direct-upload-7").textContent).toBe(
      " mod.zip could not be uploaded.",
    );
    expect(console.error).toHaveBeenCalledWith("Network down");
    expect($("send").disabled).toBe(false);
    expect($("btn").disabled).toBe(false);
    expect($("btn").innerHTML).toBe("Create <b>it</b>");
  });

  it("shows the failure as a red line with a warning icon", () => {
    init();
    fire($("pkg"), "direct-upload:error", failure(7, "Network down"));
    const box = $("direct-upload-7");
    expect(box.children).toHaveLength(1);
    const line = box.firstElementChild;
    expect(line.tagName).toBe("DIV");
    expect(line.className).toBe("text-danger small");
    expect(line.children).toHaveLength(1);
    expect(line.firstElementChild.tagName).toBe("I");
    expect(line.firstElementChild.className).toBe("fa fa-exclamation-triangle");
    expect(line.firstElementChild.textContent).toBe("");
    expect(line.textContent).toBe(" mod.zip could not be uploaded.");
  });

  it("shows a failed file's name with markup as text", () => {
    init();
    const name = "<img src=x>photo.zip";
    fire($("pkg"), "direct-upload:error", failure(7, "x", name));
    const line = $("direct-upload-7").firstElementChild;
    expect(line.textContent).toBe(` ${name} could not be uploaded.`);
    expect(line.querySelectorAll("*")).toHaveLength(1);
    expect(document.querySelector("img")).toBeNull();
  });

  it("shows a file name with markup as text in the progress bar", () => {
    fire($("pkg"), "direct-upload:initialize", {
      id: 7,
      file: { name: "<b>bold</b>.zip" },
    });
    const name = $("direct-upload-7").querySelector(".direct-upload__filename");
    expect(name.textContent).toBe("<b>bold</b>.zip");
    expect(name.children).toHaveLength(0);
  });

  it("says a file is too big when the server answers 413, and only then", () => {
    const told = (error, name = "mod.zip") => {
      document.body.innerHTML = PAGE;
      init();
      fire($("pkg"), "direct-upload:error", failure(7, error, name));
      return $("direct-upload-7").textContent.trim();
    };
    const refused = (name, status) =>
      `Error creating Blob for "${name}". Status: ${status}`;

    expect(told(refused("mod.zip", 413))).toBe("mod.zip is too big.");
    expect(told(refused("mod.zip", 422))).toBe(
      "mod.zip could not be uploaded.",
    );
    const name = "Status: 413";
    expect(told(refused(name, 500), name)).toBe(
      "Status: 413 could not be uploaded.",
    );
  });

  it("copes with a failure for an unknown upload outside a form", () => {
    document.body.innerHTML = '<input type="file" id="pkg">';
    fire($("pkg"), "direct-upload:error", failure(5));
  });
});

describe("a failed try", () => {
  // What Active Storage does before it says a file starts
  const startFile = (id) => {
    const field = document.createElement("input");
    field.type = "hidden";
    field.name = "files[]";
    field.id = `field-${id}`;
    $("pkg").before(field);
    fire($("pkg"), "direct-upload:start", { id });
  };
  const init = (id) =>
    fire($("pkg"), "direct-upload:initialize", {
      id,
      file: { name: `${id}.zip` },
    });

  it("hides the video fields while files go up and shows them again when one fails", () => {
    const hidden = () =>
      ["video", "video-label", "video-2", "video-label-2"].map((id) =>
        $(id).classList.contains("d-none"),
      );
    init(1);
    startFile(1);
    expect(hidden()).toEqual([true, true, true, true]);

    fire($("pkg"), "direct-upload:error", failure(1));

    expect(hidden()).toEqual([false, false, false, false]);
  });

  it("takes away the fields and lines of the other files, and keeps the failed one's line", () => {
    $("pkg").insertAdjacentHTML(
      "beforebegin",
      '<input type="hidden" name="files[]" id="saved">',
    );
    [1, 2, 3].forEach(init);
    startFile(1);
    fire($("pkg"), "direct-upload:end", { id: 1 });
    startFile(2);
    // Active Storage removes the failed file's field itself
    $("field-2").remove();

    fire($("pkg"), "direct-upload:error", failure(2));

    expect($("field-1")).toBeNull();
    expect($("saved")).not.toBeNull();
    expect($("direct-upload-1")).toBeNull();
    expect($("direct-upload-3")).toBeNull();
    expect($("direct-upload-2")).not.toBeNull();
  });

  it("takes the failed line away when a new try begins", () => {
    init(1);
    fire($("pkg"), "direct-upload:error", failure(1));

    init(4);
    init(5);

    expect($("direct-upload-1")).toBeNull();
    expect($("direct-upload-4")).not.toBeNull();
    expect($("direct-upload-5")).not.toBeNull();
  });

  it("says which file failed outside a form too", () => {
    document.body.innerHTML = '<input type="file" id="pkg">';
    init(1);
    fire($("pkg"), "direct-upload:error", failure(1, "x", "1.zip"));
    expect($("direct-upload-1").textContent).toBe(
      " 1.zip could not be uploaded.",
    );
  });

  it("marks no field for an upload from the editor", () => {
    document.body.innerHTML =
      '<input type="hidden" id="body"><trix-editor></trix-editor>';
    fire(document.querySelector("trix-editor"), "direct-upload:start", {});
    expect($("body").dataset.uploadField).toBeUndefined();
  });
});

describe("a page shown again from a copy", () => {
  const shown = (persisted) => {
    const event = new Event("pageshow");
    event.persisted = persisted;
    dispatchEvent(event);
  };
  const form = () => document.querySelector("form");
  // A form as it stands after (or while) its file went up
  const upload = () => {
    $("pkg").dataset.directUploadUrl = "/uploads";
    fire($("pkg"), "direct-upload:initialize", {
      id: 1,
      file: { name: "a.zip" },
    });
    const field = document.createElement("input");
    field.type = "hidden";
    field.id = "field";
    $("pkg").before(field);
    fire($("pkg"), "direct-upload:start", { id: 1 });
    $("pkg").disabled = true;
  };
  const expectAsBefore = () => {
    expect($("field")).toBeNull();
    expect($("direct-upload-1")).toBeNull();
    expect($("send").value).toBe("Save");
    expect($("send").disabled).toBe(false);
    expect($("btn").innerHTML).toBe("Create <b>it</b>");
    expect($("pkg").disabled).toBe(false);
    expect($("video-label").classList.contains("d-none")).toBe(false);
    expect(form().hasAttribute("data-direct-uploads-processing")).toBe(false);
  };

  it("puts back a form sent from the browser's memory", () => {
    upload();
    shown(true);
    expectAsBefore();
  });

  it("leaves a first showing and a form still uploading as they are", () => {
    upload();
    shown(false);
    expect($("field")).not.toBeNull();
    form().setAttribute("data-direct-uploads-processing", "");
    shown(true);
    expect($("field")).not.toBeNull();
    expect($("send").disabled).toBe(true);
  });

  it("puts back a form Turbo copied while it was uploading", () => {
    upload();
    form().setAttribute("data-direct-uploads-processing", "");
    dispatchEvent(new Event("turbo:load"));
    expectAsBefore();
  });

  it("puts back a form Turbo copied after its upload had finished", () => {
    upload();
    fire($("pkg"), "direct-upload:end", { id: 1 });
    dispatchEvent(new Event("turbo:load"));
    expectAsBefore();
  });

  it("leaves a form with no upload alone", () => {
    $("btn").disabled = true;
    shown(true);
    dispatchEvent(new Event("turbo:load"));
    expect($("btn").disabled).toBe(true);
  });

  it("leaves a button the upload never touched disabled", () => {
    upload();
    delete $("btn").dataset.originalText;
    shown(true);
    expect($("btn").disabled).toBe(true);
  });
});

describe("direct upload details", () => {
  const init = (id = 7, name = "mod.zip") =>
    fire($("pkg"), "direct-upload:initialize", { id, file: { name } });

  it("hides all four video fields when an upload begins", () => {
    init();
    for (const id of ["video", "video-label", "video-2", "video-label-2"]) {
      expect($(id).classList.contains("d-none")).toBe(true);
    }
  });

  it("starts the bar empty at 0%", () => {
    init();
    expect($("direct-upload-progress-7").style.width).toBe("0%");
    expect($("direct-upload-percent-7").textContent).toBe("0%");
    expect(
      $("direct-upload-progress-7").classList.contains("progress-bar-animated"),
    ).toBe(true);
  });

  it("remembers each button's text, taking an input's value", () => {
    init();
    expect($("send").dataset.originalText).toBe("Save");
    expect($("btn").dataset.originalText).toBe("Create <b>it</b>");
  });

  it("puts the file name into the progress box as text", () => {
    init(7, "<b id='bold'>x</b>.zip");
    expect($("bold")).toBeNull();
    expect($("direct-upload-7").textContent).toContain(
      "<b id='bold'>x</b>.zip",
    );
  });

  it("leaves a button whose text was never saved as it is on failure", () => {
    $("btn").disabled = true;
    fire($("pkg"), "direct-upload:error", failure(7));
    expect($("btn").disabled).toBe(false);
    expect($("btn").innerHTML).toBe("Create <b>it</b>");
  });

  it("keeps the buttons disabled when the upload ends", () => {
    init();
    fire($("pkg"), "direct-upload:end", { id: 7 });
    expect($("btn").disabled).toBe(true);
    expect($("send").disabled).toBe(true);
  });

  it("leaves other uploads alone for events about an unknown upload", () => {
    init();
    $("direct-upload-7").classList.add("direct-upload--pending");
    fire($("pkg"), "direct-upload:start", { id: 99 });
    fire($("pkg"), "direct-upload:progress", { id: 99, progress: 5 });
    expect(
      $("direct-upload-7").classList.contains("direct-upload--pending"),
    ).toBe(true);
    expect($("direct-upload-progress-7").style.width).toBe("0%");
    expect($("direct-upload-percent-7").textContent).toBe("0%");
  });

  it("still says the upload is being saved on a page without a form", () => {
    document.body.innerHTML = '<input type="file" id="pkg">';
    init();
    expect(() => fire($("pkg"), "direct-upload:end", { id: 7 })).not.toThrow();
    expect($("direct-upload-percent-7").textContent).toBe(
      "Uploaded! Saving...",
    );
  });

  it("cancels the default error handling outside a form too", () => {
    document.body.innerHTML = '<input type="file" id="pkg">';
    const event = fire($("pkg"), "direct-upload:error", failure(5));
    expect(event.defaultPrevented).toBe(true);
  });

  it("handles upload events from anywhere in the window", () => {
    const outside = document.createElement("input");
    outside.id = "late";
    document.body.append(outside);
    fire(outside, "direct-upload:initialize", { id: 3, file: { name: "a" } });
    expect(outside.nextElementSibling.id).toBe("direct-upload-3");
  });
});

describe("images going up in an editor", () => {
  const form = () => document.querySelector("form");
  // An editor as Trix exposes it: its document lists the attachments. An upload
  // gives its attachment an sgid when it answers.
  const editor = (into = form(), address = "/uploads") => {
    const element = document.createElement("trix-editor");
    if (address) element.dataset.directUploadUrl = address;
    const attachments = [];
    element.editor = {
      getDocument: () => ({ getAttachments: () => [...attachments] }),
    };
    into.append(element);
    const tell = (type, attachment) => {
      const event = new Event(`trix-attachment-${type}`, { bubbles: true });
      event.attachment = attachment;
      element.dispatchEvent(event);
    };
    return {
      element,
      paste() {
        const attributes = {};
        const attachment = { attributes, file: { name: "a.png" } };
        attachment.hasAttribute = (name) => name in attributes;
        attachment.remove = () => {
          attachments.splice(attachments.indexOf(attachment), 1);
          tell("remove", attachment);
        };
        attachments.push(attachment);
        tell("add", attachment);
        return attachment;
      },
      arrive(attachment) {
        attachment.attributes.sgid = "signed";
        tell("edit", attachment);
      },
    };
  };
  const expectLocked = () => {
    expect($("send").disabled).toBe(true);
    expect($("send").value).toBe("Uploading...");
    expect($("btn").disabled).toBe(true);
    expect($("btn").textContent).toBe(" Uploading...");
  };
  const expectFree = () => {
    expect($("send").disabled).toBe(false);
    expect($("send").value).toBe("Save");
    expect($("btn").disabled).toBe(false);
    expect($("btn").innerHTML).toBe("Create <b>it</b>");
  };

  beforeEach(() => vi.stubGlobal("alert", vi.fn()));

  it("turns the send buttons off until the image's upload has answered", () => {
    const field = editor();
    const image = field.paste();
    expectLocked();

    fire(field.element, "direct-upload:end", { attachment: image });
    expectLocked();

    field.arrive(image);
    expectFree();
  });

  it("waits for the last of several images in several editors", () => {
    const [english, french] = [editor(), editor()];
    const first = english.paste();
    const second = english.paste();
    const third = french.paste();

    english.arrive(first);
    french.arrive(third);
    expectLocked();

    english.arrive(second);
    expectFree();
  });

  it("gives the buttons back when the image is taken out", () => {
    const image = editor().paste();
    expectLocked();

    image.remove();

    expectFree();
  });

  it("gives the buttons back when the image fails, not while another goes up", () => {
    const field = editor();
    const first = field.paste();
    const second = field.paste();
    const fail = (attachment) =>
      fire(field.element, "direct-upload:error", {
        attachment,
        error: "Status: 500",
      });

    fail(first);
    expectLocked();

    fail(second);
    expectFree();
  });

  it("turns them off only for an attachment that is going up", () => {
    const field = editor();
    const event = new Event("trix-attachment-add", { bubbles: true });
    event.attachment = {};
    field.element.dispatchEvent(event);
    expectFree();

    field.paste();
    expectLocked();
  });

  it("leaves another form alone, and buttons that send another form", () => {
    form().insertAdjacentHTML(
      "beforeend",
      '<button type="submit" id="other" form="elsewhere">Remove</button>',
    );
    document.body.insertAdjacentHTML(
      "beforeend",
      '<form id="elsewhere"><input type="submit" id="far"></form>',
    );

    editor().paste();

    expect($("send").disabled).toBe(true);
    expect($("other").disabled).toBe(false);
    expect($("other").textContent).toBe("Remove");
    expect($("far").disabled).toBe(false);
  });

  it("does not touch the buttons of a file being saved for an editor that takes no images", () => {
    fire($("pkg"), "direct-upload:initialize", {
      id: 1,
      file: { name: "a.zip" },
    });
    fire($("pkg"), "direct-upload:end", { id: 1 });
    const field = editor(form(), null);
    // text pasted with a picture of another site adds an attachment with no file
    for (const type of ["add", "edit", "remove"]) {
      const event = new Event(`trix-attachment-${type}`, { bubbles: true });
      event.attachment = {};
      field.element.dispatchEvent(event);
    }

    expect($("send").disabled).toBe(true);
    expect($("send").value).toBe("Saving...");
    expect($("btn").disabled).toBe(true);
  });

  it("takes no notice of an editor outside the form", () => {
    editor(document.body).paste();
    expectFree();

    editor().paste();
    expectLocked();
  });

  it("puts back a form Turbo copied while an image went up", () => {
    const field = editor();
    field.paste();
    expectLocked();
    // the copy is markup only: its editor holds no pending image
    const copy = field.element.cloneNode();
    field.element.replaceWith(copy);

    dispatchEvent(new Event("turbo:load"));

    expectFree();
  });

  it("leaves a page from the browser's memory alone while its image goes up", () => {
    editor().paste();
    const event = new Event("pageshow");
    event.persisted = true;

    dispatchEvent(event);

    expectLocked();
  });
});
