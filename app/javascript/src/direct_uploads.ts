import "@rails/actiontext";
import * as ActiveStorage from "@rails/activestorage";
import { pageText } from "./request_error";
ActiveStorage.start();

// Why a file pasted into a trix editor is refused, or null when it is taken. An
// editor with no upload address would show an image and store nothing.
function pastedFileRefusal(editor: HTMLElement, file: File) {
  if (!editor.dataset.directUploadUrl) return pageText("uploadNoImages");
  if (!file.type.startsWith("image/")) return pageText("uploadImagesOnly");
  if (file.size > 5 * 1024 * 1024) return pageText("uploadImageTooBig");
  return null;
}

// Trix asks about each file of one paste or drop on its own, one right after the
// other: a reason is told once for them all.
const toldRefusals = new Set<string>();
function tellOnce(reason: string) {
  if (toldRefusals.has(reason)) return;
  toldRefusals.add(reason);
  queueMicrotask(() => toldRefusals.delete(reason));
  alert(reason);
}

// For when images get pasted into the trix editor
document.addEventListener("trix-file-accept", (e) => {
  const refusal = pastedFileRefusal(e.target, e.file);
  if (!refusal) return;
  e.preventDefault();
  tellOnce(refusal);
});

document.addEventListener("trix-attachment-add", (e) => {
  const { attachment } = e;
  if (attachment.file) {
    console.log("Uploading:", attachment.file.name);
  }
});

// Direct Upload Event Handlers with Bootstrap Progress Bars

// Video fields some upload forms show; hidden while an upload runs
const VIDEO_FIELDS = ["video", "video-label", "video-2", "video-label-2"];

// The send buttons of the form holding the upload's input or editor, if any. A
// button with a form attribute sends another form, so it is left alone.
function submitButtons(target: Element) {
  const form = target.closest("form");
  if (!form) return [];
  return [
    ...form.querySelectorAll<HTMLInputElement | HTMLButtonElement>(
      "input[type=submit]:not([form]), button[type=submit]:not([form])",
    ),
  ];
}

// Whether an editor of that form holds an image whose upload has not answered:
// what is sent now would not have it. Action Text sets the sgid then. (Trix's
// isPending will not do: an image in a link has an address from the start.)
function editorsUploading(target: Element) {
  const editors = target.closest("form")?.querySelectorAll("trix-editor") ?? [];
  return [...editors].some((element) =>
    element.editor
      ?.getDocument()
      .getAttachments()
      .some(
        (attachment) => attachment.file && !attachment.hasAttribute("sgid"),
      ),
  );
}

// Says on a button that the form is busy. An <input> shows only its value; a
// <button> takes a spinner before the text.
function showBusy(btn: HTMLInputElement | HTMLButtonElement, text: string) {
  if (btn.tagName === "INPUT") {
    btn.value = text;
    return;
  }
  const spinner = document.createElement("i");
  spinner.className = "fa fa-spinner fa-spin me-1";
  btn.replaceChildren(spinner, ` ${text}`);
}

// Keeps a button's own label. Each file of a form announces itself, so the label
// is read only the first time, before it says the form is busy.
function keepLabel(btn: HTMLInputElement | HTMLButtonElement) {
  btn.dataset.originalText ??=
    btn.tagName === "INPUT" ? btn.value : btn.innerHTML;
}

function restoreLabel(btn: HTMLInputElement | HTMLButtonElement) {
  const label = btn.dataset.originalText;
  if (label === undefined) return;
  if (btn.tagName === "INPUT") btn.value = label;
  else btn.innerHTML = label;
  delete btn.dataset.originalText;
}

// Turns a button off, saying the form is uploading
function lockButton(btn: HTMLInputElement | HTMLButtonElement) {
  btn.disabled = true;
  keepLabel(btn);
  showBusy(btn, pageText("uploadUploading"));
}

function unlockButton(btn: HTMLInputElement | HTMLButtonElement) {
  btn.disabled = false;
  restoreLabel(btn);
}

const unlockLocked = (form: Element) =>
  submitButtons(form)
    .filter((btn) => btn.dataset.originalText !== undefined)
    .forEach(unlockButton);

// The buttons follow what the editors of the form say
function followEditorUploads(target: Element) {
  if (editorsUploading(target)) submitButtons(target).forEach(lockButton);
  else unlockLocked(target);
}

// An image is in an editor before its upload answers; the answer is an edit, and
// a failed or unwanted image is removed. An editor that takes no images leaves
// the buttons to whatever else holds them.
[
  "trix-attachment-add",
  "trix-attachment-edit",
  "trix-attachment-remove",
].forEach((type) =>
  addEventListener(type, (event) => {
    const editor = event.target as HTMLElement;
    if (editor.dataset.directUploadUrl) followEditorUploads(editor);
  }),
);

// Active Storage puts a hidden field with a file's id before the file input, and
// takes away only the failed file's one: a second try would send the files that
// went up twice. The field is marked so that a failed try can be taken back.
function markUploadField(input: HTMLElement) {
  const field = input.previousElementSibling as HTMLElement | null;
  if ((input as HTMLInputElement).type === "file" && field)
    field.dataset.uploadField = "";
}

function setVideoFieldsHidden(hidden: boolean) {
  VIDEO_FIELDS.forEach((fieldId) =>
    document.getElementById(fieldId)?.classList.toggle("d-none", hidden),
  );
}

// Takes back what a try added to a form or hid on the page, but for the line
// saying which file failed
function undoUploads(form: Element) {
  setVideoFieldsHidden(false);
  form
    .querySelectorAll("[data-upload-field], .direct-upload:not(.border-danger)")
    .forEach((element) => element.remove());
}

// The line of an earlier try's failed file goes when a new try begins
function removeFailedLines(input: Element) {
  input
    .closest("form")
    ?.querySelectorAll(".direct-upload.border-danger")
    .forEach((element) => element.remove());
}

addEventListener("direct-upload:initialize", (event) => {
  const { target, detail } = event;
  const { id, file } = detail;

  removeFailedLines(target);

  setVideoFieldsHidden(true);

  // Disable form submit buttons while uploading
  submitButtons(target).forEach(lockButton);

  // Insert Bootstrap progress bar directly below the input
  target.insertAdjacentHTML(
    "afterend",
    `
    <div id="direct-upload-${id}" class="direct-upload my-2 p-2 border rounded bg-body-tertiary">
      <div class="d-flex justify-content-between small mb-1">
        <span class="direct-upload__filename fw-bold text-truncate" style="max-width: 80%;"></span>
        <span id="direct-upload-percent-${id}" class="text-muted">0%</span>
      </div>
      <div class="progress" style="height: 10px;">
        <div id="direct-upload-progress-${id}" class="progress-bar progress-bar-striped progress-bar-animated bg-primary" role="progressbar" style="width: 0%"></div>
      </div>
    </div>
  `,
  );
  document
    .getElementById(`direct-upload-${id}`)!
    .querySelector(".direct-upload__filename")!.textContent = file.name;
});

addEventListener("direct-upload:start", (event) => {
  markUploadField(event.target);
  const { id } = event.detail;
  const element = document.getElementById(`direct-upload-${id}`);
  if (!element) return;
  element.classList.remove("direct-upload--pending");
  // Files go up one after another, and the end of the one before said "Saving...".
  submitButtons(event.target).forEach((btn) =>
    showBusy(btn, pageText("uploadUploading")),
  );
});

addEventListener("direct-upload:progress", (event) => {
  const { id, progress } = event.detail;
  const progressElement = document.getElementById(
    `direct-upload-progress-${id}`,
  );
  const percentElement = document.getElementById(`direct-upload-percent-${id}`);
  if (progressElement) progressElement.style.width = `${progress}%`;
  if (percentElement) percentElement.textContent = `${Math.round(progress)}%`;
});

// Active Storage gives only a string, which ends with the status of the answer.
// The server answers 413 to a file over its limit: trying again would not help. The
// text names no limit: what a form saves can have a lower one of its own.
function failureText(fileName: string, error: string) {
  const key = /Status: 413$/.test(error) ? "uploadTooBig" : "uploadFailed";
  return pageText(key).replace("%{file}", () => fileName);
}

// Action Text shows nothing under an editor: with its English alert cancelled it
// leaves the image there as if it had gone up.
function dropFailedImage(attachment: TrixManagedAttachment, error: string) {
  attachment.remove();
  alert(failureText(attachment.file!.name, error));
}

// The message names the uploaded file, so it is added as text, never as markup.
const errorLine = (message: string) => {
  const line = document.createElement("div");
  line.className = "text-danger small";
  const icon = document.createElement("i");
  icon.className = "fa fa-exclamation-triangle";
  line.append(icon, ` ${message}`);
  return line;
};

addEventListener("direct-upload:error", (event) => {
  event.preventDefault();
  const { id, file, error, attachment } = event.detail;
  // Active Storage's reason is English and technical: the console keeps it.
  console.error(error);
  // An editor's upload names its attachment, not a line under a file field
  if (attachment) return dropFailedImage(attachment, error);
  const element = document.getElementById(`direct-upload-${id}`);
  if (element) {
    element.classList.add("border-danger");
    element.replaceChildren(errorLine(failureText(file!.name, error)));
    const form = element.closest("form");
    if (form) undoUploads(form);
  }
  submitButtons(event.target).forEach(unlockButton);
});

addEventListener("direct-upload:end", (event) => {
  const { id } = event.detail;
  const progressElement = document.getElementById(
    `direct-upload-progress-${id}`,
  );
  const percentElement = document.getElementById(`direct-upload-percent-${id}`);
  // Active Storage ends a failed upload too, after its error took the bar away:
  // nothing is being saved then, and the buttons keep their own labels.
  if (!percentElement) return;
  progressElement!.classList.remove("progress-bar-animated");
  progressElement!.classList.add("bg-success");
  percentElement.textContent = pageText("uploadUploaded");

  submitButtons(event.target).forEach((btn) =>
    showBusy(btn, pageText("uploadSaving")),
  );
});

// When a send is over and the form is still there (the connection dropped, say),
// its buttons carry their own labels again.
addEventListener("turbo:submit-end", (event) =>
  submitButtons(event.target as HTMLFormElement).forEach(restoreLabel),
);

// A page shown again from a copy, by Back, can show a form as it was while it
// uploaded or sent. Such a form is put back as it was before, files still chosen.
function resetUploadForm(form: HTMLFormElement) {
  undoUploads(form);
  form.removeAttribute("data-direct-uploads-processing");
  unlockLocked(form);
  form
    .querySelectorAll<HTMLInputElement>(
      "input[type=file][data-direct-upload-url]",
    )
    .forEach((input) => (input.disabled = false));
}

const uploadForms = () =>
  [...document.forms].filter((form) =>
    form.querySelector("[data-upload-field], [data-original-text]"),
  );

// The browser's memory keeps the page it left as it was: a form whose upload is
// over needs putting back, one still going up (a file field's form is marked so by
// Active Storage) carries on by itself.
addEventListener("pageshow", (event) => {
  if (!event.persisted) return;
  uploadForms()
    .filter((form) => !form.hasAttribute("data-direct-uploads-processing"))
    .filter((form) => !editorsUploading(form))
    .forEach(resetUploadForm);
});

// Turbo's copy of a page is only markup: whatever it shows of an upload is over. A
// page fresh from the server shows none.
addEventListener("turbo:load", () => uploadForms().forEach(resetUploadForm));
