import { Controller } from "@hotwired/stimulus";

// Files dropped on the repository form outside its drop zones. The browser
// never opens them in place of the form: gallery images go to the photos
// uploader, files that are not images go to the project files uploader, and a
// drop that fits neither is left out with a hint naming the drop areas. Drops
// the drop zones or the description editor already took are left to them.
export default class extends Controller<HTMLElement> {
  static targets = ["photos", "files", "hint"];

  declare readonly photosTarget: HTMLInputElement;
  declare readonly filesTarget: HTMLInputElement;
  declare readonly hintTarget: HTMLElement;

  allow(event: DragEvent) {
    if (carriesFiles(event)) event.preventDefault();
  }

  drop(event: DragEvent) {
    if (!carriesFiles(event)) return;

    const taken = event.defaultPrevented;
    event.preventDefault();
    const files = Array.from(event.dataTransfer?.files ?? []);
    if (taken || files.length === 0) return;

    const uploader = this.uploaderFor(files);
    this.hintTarget.hidden = Boolean(uploader);
    if (uploader) handOver(uploader, files);
  }

  uploaderFor(files: File[]) {
    if (files.every((file) => accepts(this.photosTarget, file))) {
      return this.photosTarget;
    }
    if (!files.some((file) => file.type.startsWith("image/"))) {
      return this.filesTarget;
    }
    return null;
  }
}

function carriesFiles(event: DragEvent) {
  return Boolean(event.dataTransfer?.types.includes("Files"));
}

function accepts(input: HTMLInputElement, file: File) {
  return input.accept
    .split(",")
    .map((type) => type.trim())
    .includes(file.type);
}

// The uploader takes the files as if they had been chosen in its own picker.
function handOver(input: HTMLInputElement, files: File[]) {
  const transfer = new DataTransfer();
  files.forEach((file) => transfer.items.add(file));
  input.files = transfer.files;
  input.dispatchEvent(new Event("change"));
}
