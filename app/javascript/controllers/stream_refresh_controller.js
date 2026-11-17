import { Controller } from "@hotwired/stimulus";
import { Turbo } from "@hotwired/turbo-rails";

// Stimulus defines the value accessors at runtime; this tells the type checker.
const TypedController = /** @type {new () => Controller<HTMLElement> & {
  urlValue: string,
}} */ (/** @type {unknown} */ (Controller));

// Wraps a live stream (turbo_stream_from). A broadcast sent after the server
// rendered the page but before the stream's subscription was confirmed never
// reaches the page, so each time the subscription is confirmed (on load, on a
// page restored with Back, on a reconnect) the page loads the stream's update
// once from the url value.
export default class extends TypedController {
  static values = { url: String };

  connect() {
    this.observer = new MutationObserver((records) => this.confirmed(records));
    // turbo-rails sets "connected" on the stream source when the server
    // confirms the subscription, and removes it when the connection is lost.
    this.observer.observe(this.element, {
      subtree: true,
      attributeFilter: ["connected"],
    });
    // A subscription confirmed before the controller attached gave no record.
    if (this.element.querySelector("[connected]")) this.refresh();
  }

  disconnect() {
    this.observer.disconnect();
  }

  confirmed(records) {
    if (records.some(({ target }) => target.hasAttribute("connected"))) {
      this.refresh();
    }
  }

  async refresh() {
    const response = await fetch(this.urlValue, {
      headers: { Accept: "text/vnd.turbo-stream.html" },
    });
    if (response.ok) Turbo.renderStreamMessage(await response.text());
  }
}
