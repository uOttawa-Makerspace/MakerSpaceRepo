import Sortable from "sortablejs";

// Items still shown; removed server items are hidden until the form is saved.
const VISIBLE_ITEMS = ".file-upload-item-preview:not([hidden])";

//  Unique index counter
let counter = Date.now();
function getNextCounter() {
  return counter++;
}

//
// POSITION TRACKING
//
function updatePositions(container: Element) {
  container.querySelectorAll(VISIBLE_ITEMS).forEach((item, index) => {
    const input = item.querySelector<HTMLInputElement>(
      "[data-file-upload-position]",
    );
    if (input) input.value = index as unknown as string;
  });
}

// Only a sortable pane is renumbered: an unsortable one keeps the positions
// the server rendered.
function isSortable(container: Element) {
  return container.hasAttribute("data-file-upload-sortable");
}

function renumber(container: Element) {
  if (isSortable(container)) updatePositions(container);
}

//
// DRAG HANDLE
//
// The pane may carry the drag handle's and delete button's words in the
// reader's language.
function dragHandle(container: HTMLElement) {
  const handle = document.createElement("span");
  handle.classList.add("file-upload-drag-handle");
  handle.innerHTML = "&#x2630;";
  handle.title = container.dataset.fileUploadDragLabel || "Drag to reorder";
  return handle;
}

//
// FILE TYPE CHECK
//
function isFileAccepted(file: File, accept: string) {
  if (!accept) return true;
  return accept
    .split(",")
    .map((t) => t.trim().toLowerCase())
    .some((type) => {
      if (type.startsWith(".")) return file.name.toLowerCase().endsWith(type);
      if (type.endsWith("/*"))
        return file.type.startsWith(type.replace("/*", "/"));
      return file.type === type;
    });
}

//
// BUILD A SINGLE PREVIEW ITEM
//

// Thumbnail (decorative: the file name beside it names the item). A file the
// browser cannot show is replaced by a placeholder.
function thumbnail(file: File) {
  const img = document.createElement("img");
  img.alt = "";
  const objectURL = URL.createObjectURL(file);
  img.addEventListener("error", () => {
    URL.revokeObjectURL(objectURL);
    const placeholder = document.createElement("div");
    placeholder.classList.add("file-upload-preview-failed");
    img.replaceWith(placeholder);
  });
  img.addEventListener("load", () => URL.revokeObjectURL(objectURL));
  img.src = objectURL;
  return img;
}

function nameLabel(file: File) {
  const nameSpan = document.createElement("span");
  nameSpan.textContent = file.name;
  nameSpan.title = file.name;
  return nameSpan;
}

// Hidden <input type="file"> carrying the actual blob
function hiddenFileField(file: File, name: string) {
  const fileInput = document.createElement("input");
  fileInput.type = "file";
  fileInput.hidden = true;
  const dt = new DataTransfer();
  dt.items.add(file);
  fileInput.files = dt.files;
  fileInput.name = name;
  return fileInput;
}

function positionField(name: string) {
  const posInput = document.createElement("input");
  posInput.type = "hidden";
  posInput.name = name;
  posInput.dataset.fileUploadPosition = "";
  posInput.value = "0";
  return posInput;
}

function deleteButton(preview: Element, previewContainer: HTMLElement) {
  const deleteBtn = document.createElement("button");
  deleteBtn.textContent =
    previewContainer.dataset.fileUploadDeleteLabel || "Delete";
  deleteBtn.type = "button";
  deleteBtn.classList.add("file-upload-item-delete");
  deleteBtn.addEventListener("click", (e) => {
    e.preventDefault();
    preview.remove();
    renumber(previewContainer);
  });
  return deleteBtn;
}

function appendFileToPreview(
  file: File,
  previewContainer: HTMLElement,
  fieldPrefix: string,
  fieldSuffix: string | undefined,
) {
  const sortable = isSortable(previewContainer);
  const item = `${fieldPrefix}[${getNextCounter()}]`;

  const preview = document.createElement("div");
  preview.classList.add("file-upload-item-preview");
  if (sortable) preview.appendChild(dragHandle(previewContainer));
  preview.appendChild(thumbnail(file));
  preview.appendChild(nameLabel(file));
  // Sometimes uploads are sent to a separate model (old paperclip), sometimes
  // they're attached via has_many_attached (activestore). This allows us to
  // have both.
  const fileName = fieldSuffix ? `${item}[${fieldSuffix}]` : `${fieldPrefix}[]`;
  preview.appendChild(hiddenFileField(file, fileName));
  // Only a nested sortable item sends its position
  if (sortable && fieldSuffix) {
    preview.appendChild(positionField(`${item}[position]`));
  }
  preview.appendChild(deleteButton(preview, previewContainer));

  previewContainer.appendChild(preview);
  renumber(previewContainer);
}

//
// ADD FILES (chosen or dropped), up to the input's limit counting the items
// already shown
//
function addFiles(
  files: File[],
  input: HTMLInputElement,
  previewContainer: HTMLElement,
) {
  const { fileUploadLimit, fileUploadPrefix, fileUploadSuffix } = input.dataset;
  const limit = parseInt(fileUploadLimit as string, 10);
  const current = previewContainer.querySelectorAll(VISIBLE_ITEMS).length;

  files.forEach((file, i) => {
    if (!limit || i + current < limit) {
      appendFileToPreview(
        file,
        previewContainer,
        fileUploadPrefix!,
        fileUploadSuffix,
      );
    }
  });
}

//
// FILE INPUT change HANDLER
//
function onFileUpload(evt: Event) {
  const input = evt.currentTarget as HTMLInputElement;
  const previewContainer = document.querySelector<HTMLElement>(
    input.dataset.fileUploadPreviewSelector!,
  )!;
  addFiles(Array.from(input.files!), input, previewContainer);
  input.value = null!;
}

//
// SORTABLE (SortableJS)
//
function setupSortable(container: HTMLElement) {
  // Add drag handles to any pre-existing server-rendered items
  container.querySelectorAll(".file-upload-item-preview").forEach((item) => {
    if (!item.querySelector(".file-upload-drag-handle")) {
      item.prepend(dragHandle(container));
    }
  });

  Sortable.create(container, {
    animation: 150,
    handle: ".file-upload-drag-handle",
    ghostClass: "file-upload-dragging",
    chosenClass: "file-upload-chosen",
    dragClass: "file-upload-drag",
    filter: "[hidden]", // skip hidden (soft-deleted) items
    preventOnFilter: false,
    onEnd: () => updatePositions(container),
  });
  updatePositions(container);
}

//
// DROP ZONE
//
// Drags that carry no files (text, links) are left to the browser
function onFileDrag(
  dropZone: HTMLElement,
  type: "dragenter" | "dragover" | "dragleave",
  handler: (e: DragEvent) => void,
) {
  dropZone.addEventListener(type, (e) => {
    if (e.dataTransfer!.types.includes("Files")) handler(e);
  });
}

function setupDropZone(
  dropZone: HTMLElement,
  fileInput: HTMLInputElement,
  previewContainer: HTMLElement,
) {
  // Entering a child of the zone fires another dragenter before the dragleave
  // of the zone, so the highlight is cleared only when every enter has left.
  let enterCount = 0;

  onFileDrag(dropZone, "dragenter", (e) => {
    e.preventDefault();
    enterCount++;
    dropZone.classList.add("file-upload-drop-active");
  });

  onFileDrag(dropZone, "dragover", (e) => {
    e.preventDefault();
    e.dataTransfer!.dropEffect = "copy";
  });

  onFileDrag(dropZone, "dragleave", () => {
    enterCount = Math.max(enterCount - 1, 0);
    if (enterCount === 0) dropZone.classList.remove("file-upload-drop-active");
  });

  dropZone.addEventListener("drop", (e) => {
    if (!e.dataTransfer!.files.length) return;
    e.preventDefault();
    e.stopPropagation();
    enterCount = 0;
    dropZone.classList.remove("file-upload-drop-active");

    const accepted = Array.from(e.dataTransfer!.files).filter((file) =>
      isFileAccepted(file, fileInput.accept),
    );
    addFiles(accepted, fileInput, previewContainer);
  });
}

//
// BOOTSTRAP
//
// Fallback to name if data-file-upload-prefix is missing; an empty result
// means there is no prefix
function fieldPrefix(target: HTMLInputElement) {
  return target.dataset.fileUploadPrefix || target.name.replace(/\[\]$/, "");
}

// Default suffix for nested attributes, by the first match in the prefix
const DEFAULT_SUFFIXES = [
  ["photos_attributes", "image"],
  ["repo_files_attributes", "file"],
];

// Infer default suffix for nested attributes if not specified
function applyDefaultSuffix(target: HTMLInputElement, prefix: string) {
  if (target.dataset.fileUploadSuffix) return;
  const match = DEFAULT_SUFFIXES.find(([nested]) => prefix.includes(nested));
  if (match) target.dataset.fileUploadSuffix = match[1];
}

// Pre-existing items: hook up delete buttons
function setupExistingDeletes(preview: Element) {
  preview
    .querySelectorAll<HTMLElement>(".file-upload-item-preview")
    .forEach((box) => {
      const deleteBtn = box.querySelector("[data-file-upload-item-delete]");
      const destroyInput = box.querySelector<HTMLInputElement>(
        "[data-file-upload-hidden-destroy]",
      );
      if (!deleteBtn || !destroyInput) return;
      deleteBtn.addEventListener("click", () => {
        box.hidden = true;
        destroyInput.value = true as unknown as string;
        renumber(preview);
      });
    });
}

function createFileInput(target: HTMLInputElement) {
  if (target.dataset.fileUploadInitialized) return;
  target.dataset.fileUploadInitialized = "true";

  const prefix = fieldPrefix(target);
  if (!prefix) {
    console.warn("file_upload: data-file-upload-prefix is required on", target);
    return;
  }

  // Without its preview pane the input stays a plain file field: it keeps its
  // name, so the chosen files are still submitted with the form.
  const preview = document.querySelector<HTMLElement>(
    target.dataset.fileUploadPreviewSelector as string,
  );
  if (!preview) {
    console.warn(
      "file_upload: preview pane not found for selector " +
        target.dataset.fileUploadPreviewSelector,
    );
    return;
  }

  enhance(target, prefix, preview);
}

// The input hands its files to hidden fields in the preview pane, so it
// stops carrying a name itself.
function enhance(
  target: HTMLInputElement,
  prefix: string,
  preview: HTMLElement,
) {
  target.dataset.fileUploadPrefix = prefix;
  applyDefaultSuffix(target, prefix);
  target.removeAttribute("name");
  target.addEventListener("change", onFileUpload);

  setupExistingDeletes(preview);

  // Sortable reordering (gallery images)
  if (isSortable(preview)) setupSortable(preview);

  // Drop zone
  const dropZone = target.closest<HTMLElement>(".file-upload-drop-zone");
  if (dropZone) setupDropZone(dropZone, target, preview);
}

//
// ENTRY POINT
//
function init() {
  document
    .querySelectorAll<HTMLInputElement>(
      "input[type=file][data-file-upload-helper]",
    )
    .forEach((el) => createFileInput(el));
}

document.addEventListener("turbo:load", init);
if (document.readyState !== "loading") {
  init();
} else {
  document.addEventListener("DOMContentLoaded", init);
}
