import { Controller } from "@hotwired/stimulus";
import { Modal } from "bootstrap";

import { latestOnly } from "../src/latest_only.js";
import { reportFailure, requestText } from "../src/request_error.js";

export default class extends Controller {
  static targets = ["id", "title"];

  id = null;
  url = null;
  name = null;
  modal = null;
  title = null;
  bootstrapModal = null;
  latest = latestOnly();

  openModal(event) {
    const data = event.currentTarget.dataset;
    this.id = data.id;
    this.title = data.title;
    this.url = data.url;
    this.name = data.name;
    this.modal = document.getElementById(`${this.name}-modal`);

    if (this.hasIdTarget) {
      this.idTargets.forEach((idTarget) => (idTarget.innerText = data.id));
    }
    if (this.hasTitleTarget) {
      this.titleTargets.forEach(
        (titleTarget) => (titleTarget.innerText = data.title),
      );
    }
    this.open();
  }

  // The dialog opens only with the page it asked for; a refusal is said instead.
  async open() {
    const body = document.getElementById(`${this.name}-body`);
    body.innerHTML = ""; // clear previous content
    let html;
    try {
      // Marked as a background request, so a refused fragment is answered 403, not redirected to a whole page.
      // Of two quick presses, only the last one's page goes into the dialog.
      html = await this.latest(
        requestText(this.url, {
          headers: { "X-Requested-With": "XMLHttpRequest" },
        }),
      );
    } catch (error) {
      reportFailure(error);
      return;
    }
    body.innerHTML = "";
    body.appendChild(document.createRange().createContextualFragment(html));

    // Create and show native Bootstrap modal instance
    this.bootstrapModal = Modal.getOrCreateInstance(this.modal);
    this.bootstrapModal.show();
  }

  close() {
    if (!this.name) {
      this.name = this.element.id.replace("-modal", "");
    }
    if (!this.modal) {
      this.modal = this.element;
    }

    if (this.bootstrapModal) {
      this.bootstrapModal.hide();
    } else {
      const instance = Modal.getInstance(this.modal);
      if (instance) instance.hide();
    }
  }
}
