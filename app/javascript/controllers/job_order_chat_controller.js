import { Controller } from "@hotwired/stimulus";

// The chat box of a job order page. While the box is on the page it reloads
// the messages every minute; a sent message disables the send button until
// the server answers, then clears the field and reloads the messages. The
// reload stops when the box leaves the page.
export default class extends Controller {
  static targets = ["messages", "form", "send"];
  static values = { url: String, interval: { type: Number, default: 60000 } };

  connect() {
    const { intervalValue } = /** @type {any} */ (this);
    this.timer = setInterval(() => this.refresh(), intervalValue);
  }

  disconnect() {
    clearInterval(this.timer);
  }

  sending() {
    /** @type {any} */ (this).sendTarget.disabled = true;
  }

  sent() {
    const { sendTarget, formTarget } = /** @type {any} */ (this);
    sendTarget.disabled = false;
    formTarget.reset();
    this.refresh();
  }

  async refresh() {
    const { urlValue } = /** @type {any} */ (this);
    const response = await fetch(urlValue, {
      headers: { Accept: "text/html" },
    });
    this.show(await response.text());
  }

  // Keeps the reader at the newest message when they were already there.
  /** @param {string} html */
  show(html) {
    const container = /** @type {any} */ (this).messagesTarget;
    const atEnd =
      container.scrollTop + container.clientHeight === container.scrollHeight;
    if (html.trim() !== "") container.innerHTML = html;
    if (atEnd) container.scrollTop = container.scrollHeight;
  }
}
