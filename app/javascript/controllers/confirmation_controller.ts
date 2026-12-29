import { Controller } from "@hotwired/stimulus";

// Asks for confirmation before a button, link or form acts. The element is
// rendered disabled by the server, so a click before this controller connects
// cannot reach the server unconfirmed; connecting enables it. When the person
// declines, the click or submit is cancelled before Turbo or the browser sees it.
// On a form that uploads files directly, Active Storage holds back the submit and
// clicks the button again itself once the files are up: the answer already given
// covers that one click, which a script makes and so is not a trusted event.
export default class extends Controller<HTMLElement> {
  static values = { message: String };
  declare readonly messageValue: string;
  declare uploadWillClick: boolean | undefined;

  connect() {
    if ("disabled" in this.element) {
      (this.element as HTMLButtonElement).disabled = false;
    }
  }

  ask(event: Event) {
    if (this.clickAfterUpload(event)) return;
    if (window.confirm(this.messageValue)) {
      // Lets a script act only after an accepted prompt, whatever the order of click listeners.
      this.dispatch("confirmed");
      this.uploadWillClick = this.filesAwaitUpload();
      return;
    }
    event.preventDefault();
    // Stops other listeners on this element and Turbo's own handlers from acting on a declined click.
    event.stopImmediatePropagation();
  }

  clickAfterUpload(event: Event) {
    const covered = this.uploadWillClick && !event.isTrusted;
    this.uploadWillClick = false;
    return covered;
  }

  filesAwaitUpload() {
    // a link or a form has no form of its own
    const { form } = this.element as HTMLButtonElement;
    const inputs =
      form?.querySelectorAll<HTMLInputElement>(
        "input[type=file][data-direct-upload-url]",
      ) ?? [];
    return [...inputs].some((input) => input.files?.length);
  }
}
