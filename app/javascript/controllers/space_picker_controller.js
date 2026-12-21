import { Controller } from "@hotwired/stimulus";
import { csrfHeaders } from "../src/csrf";
import { reportFailure, requestJson } from "../src/request_error";

// The "current space" select: choosing a space saves it as the user's current
// space, tells the server which page it was chosen on, and reloads the page.
// A refused or failed request shows the usual error toast and leaves the page.
export default class extends Controller {
  async change() {
    const href = window.location.href;
    try {
      await requestJson("/staff_dashboard/change_space", {
        method: "PUT",
        credentials: "include",
        headers: csrfHeaders({
          "Content-Type": "application/json",
          Accept: "application/json",
        }),
        body: JSON.stringify({
          space_id: /** @type {HTMLSelectElement} */ (this.element).value,
          training: href.includes("training_sessions"),
          questions: href.includes("questions"),
          shifts: href.includes("shifts"),
        }),
      });
      window.location.reload();
    } catch (error) {
      reportFailure(error);
    }
  }
}
