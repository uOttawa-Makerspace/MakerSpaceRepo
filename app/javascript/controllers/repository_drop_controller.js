import { AccessorController } from "../src/accessor_controller.js";

// Files dropped on the repository form outside its drop zones. The browser
// never opens them in place of the form: gallery images go to the photos
// uploader, files that are not images go to the project files uploader, and a
// drop that fits neither is left out with a hint naming the drop areas. Drops
// the drop zones or the description editor already took are left to them.
export default class extends AccessorController {
  static targets = ["photos", "files", "hint"];

  /** @param {DragEvent} event */
  allow(event) {
    if (carriesFiles(event)) event.preventDefault();
  }

  /** @param {DragEvent} event */
  drop(event) {
    if (!carriesFiles(event)) return;

    const taken = event.defaultPrevented;
    event.preventDefault();
    const files = Array.from(event.dataTransfer?.files ?? []);
    if (taken || files.length === 0) return;

    const uploader = this.uploaderFor(files);
    this.hintTarget.hidden = Boolean(uploader);
    if (uploader) handOver(uploader, files);
  }

  /** @param {File[]} files */
  uploaderFor(files) {
    if (files.every((file) => accepts(this.photosTarget, file))) {
      return this.photosTarget;
    }
    if (!files.some((file) => file.type.startsWith("image/"))) {
      return this.filesTarget;
    }
    return null;
  }
}

/** @param {DragEvent} event */
function carriesFiles(event) {
  return Boolean(event.dataTransfer?.types.includes("Files"));
}

/**
 * @param {HTMLInputElement} input
 * @param {File} file
 */
function accepts(input, file) {
  return input.accept
    .split(",")
    .map((type) => type.trim())
    .includes(file.type);
}

// The uploader takes the files as if they had been chosen in its own picker.
/**
 * @param {HTMLInputElement} input
 * @param {File[]} files
 */
function handOver(input, files) {
  const transfer = new DataTransfer();
  files.forEach((file) => transfer.items.add(file));
  input.files = transfer.files;
  input.dispatchEvent(new Event("change"));
}
