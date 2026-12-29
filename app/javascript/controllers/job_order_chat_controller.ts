import { Controller } from "@hotwired/stimulus";

// A request the controller aborted itself is not a failure: it answers nothing.
function ignoreAbort(error: Error): null {
  if (error.name !== "AbortError") throw error;
  return null;
}

// The chat box of a job order page. While the box is on the page it reloads
// the messages every minute; a sent message disables the send button until
// the server answers, then reloads the messages and, when the server took the
// message, clears the field. The reload stops when the box leaves the page.
export default class extends Controller {
  static targets = ["messages", "form", "send"];
  static values = { url: String, interval: { type: Number, default: 60000 } };
  declare readonly messagesTarget: HTMLElement;
  declare readonly formTarget: HTMLFormElement;
  declare readonly sendTarget: HTMLButtonElement;
  declare readonly urlValue: string;
  declare readonly intervalValue: number;
  declare requests: AbortController;
  declare timer: ReturnType<typeof setInterval>;

  connect() {
    const { intervalValue } = this;
    this.requests = new AbortController();
    this.timer = setInterval(() => this.refresh(), intervalValue);
  }

  // Stops the reload, and drops a reload still on its way.
  disconnect() {
    clearInterval(this.timer);
    this.requests.abort(
      new DOMException("The chat box left the page", "AbortError"),
    );
  }

  sending() {
    this.sendTarget.disabled = true;
  }

  // A refused message stays in the field, so it can be sent again.
  sent(event: CustomEvent<{ success: boolean }>) {
    const { sendTarget, formTarget } = this;
    sendTarget.disabled = false;
    if (event.detail.success) formTarget.reset();
    this.refresh();
  }

  // Shows the messages the server answers; a refused request, or an answer
  // that arrives after the box has left the page, changes nothing.
  async refresh() {
    const { signal } = this.requests;
    const html = await this.messagesHtml(signal).catch(ignoreAbort);
    if (html !== null && !signal.aborted) this.show(html);
  }

  // The messages the server answers, or null when it refused the request.
  async messagesHtml(signal: AbortSignal) {
    const { urlValue } = this;
    const response = await fetch(urlValue, {
      headers: { Accept: "text/html" },
      signal,
    });
    return response.ok ? response.text() : null;
  }

  // Keeps the reader at the newest message when they were already there.
  show(html: string) {
    const container = this.messagesTarget;
    const atEnd =
      container.scrollTop + container.clientHeight === container.scrollHeight;
    if (html.trim() !== "") container.innerHTML = html;
    if (atEnd) container.scrollTop = container.scrollHeight;
  }
}
