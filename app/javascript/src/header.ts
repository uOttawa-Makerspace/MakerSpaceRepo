import { Turbo } from "@hotwired/turbo-rails";
import { csrfHeaders } from "./csrf";
import { reportFailure, requestJson } from "./request_error";

// The site header: puts the cursor in the sign-in dialog when it opens, and
// saves the page shown when the quick access pin is pressed.
document.addEventListener("turbo:load", function () {
  const loginModal = document.getElementById("loginModal");
  if (loginModal) {
    loginModal.addEventListener("shown.bs.modal", () => {
      loginModal
        .querySelector<HTMLElement>("#login_modal_username_email")!
        .focus();
    });
  }

  const pin = document.getElementById("add-new-quick-access");
  if (pin) {
    pin.addEventListener("click", () => {
      // Get window title and path
      let title = document.title.split("|").at(0)!.trim();
      // A page whose own address cannot be visited names the one to save.
      const named = pin.dataset.path;
      let path = named || window.location.pathname;
      // Send request to server
      requestJson("/quick_access_links/create", {
        method: "POST",
        headers: csrfHeaders({
          "Content-Type": "application/json",
          accept: "application/json",
        }),
        body: JSON.stringify({
          name: title,
          path: path,
        }),
      })
        .then(() => Turbo.visit(named || window.location.href))
        .catch(reportFailure);
    });
  }
});
