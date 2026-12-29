import { Controller } from "@hotwired/stimulus";

// A form that comes back to the page it is on (the header's language switch, the
// look of a calendar) returns to the address as it is when it is pressed, with
// what the page changed since it loaded (a calendar's week and filters), rather
// than the one the server wrote in return_to. A page shown at a form's post
// address keeps the server's value: the paths differ there.
export default class extends Controller {
  keep() {
    const form = /** @type {HTMLFormElement} */ (this.element);
    const field = /** @type {HTMLInputElement} */ (
      form.elements.namedItem("return_to")
    );
    const written = new URL(field.value, window.location.origin);
    if (written.pathname !== window.location.pathname) return;

    const url = new URL(window.location.href);
    url.searchParams.delete("locale");
    field.value = url.pathname + url.search;
  }
}
