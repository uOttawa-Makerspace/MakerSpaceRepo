import { Controller } from "@hotwired/stimulus";

// A request the controller aborted itself is not a failure: it answers nothing.
/** @returns {null} */
function ignoreAbort(error) {
  if (error.name !== "AbortError") throw error;
  return null;
}

// The chat box of a job order page. While the box is on the page it reloads
// the messages every minute; a sent message disables the send button until
// the server answers, then clears the field and reloads the messages. The
// reload stops when the box leaves the page.
export default class extends Controller {
  static targets = ["messages", "form", "send"];
  static values = { url: String, interval: { type: Number, default: 60000 } };

  connect() {
    const { intervalValue } = /** @type {any} */ (this);
    this.requests = new AbortController();
    this.timer = setInterval(() => this.refresh(), intervalValue);
  }

  // Stops the reload, and drops a reload still on its way.
  disconnect() {
    clearInterval(this.timer);
    this.requests.abort();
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

  // Shows the messages the server answers; a refused request, or an answer
  // that arrives after the box has left the page, changes nothing.
  async refresh() {
    const { urlValue } = /** @type {any} */ (this);
    const { signal } = this.requests;
    const response = await fetch(urlValue, {
      headers: { Accept: "text/html" },
      signal,
    }).catch(ignoreAbort);
    if (!response?.ok) return;
    const html = await response.text();
    if (!signal.aborted) this.show(html);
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
