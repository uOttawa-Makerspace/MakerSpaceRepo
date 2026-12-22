import { Turbo } from "@hotwired/turbo-rails";
import { csrfHeaders } from "./csrf";
/**
 *
 * This JS deals with the navbar and login modal
 * Reduce padding on scroll
 * Previously this dealt with dark mode, but the redesign does not include it
 * If needed, it must be implemented using bootstrap instead
 * Autofocus on the login modal
 */

// One scroll listener for the whole visit: it reads the header of the page
// shown, so Turbo page loads need not add another.
document.addEventListener("scroll", function () {
  // Add a small buffer between triggers
  // So header doesn't jump around when exactly on the edge
  // And actually get height of banner
  let header = document.querySelector("#sticky-header");
  if (!header) return;
  let threshold = header.clientHeight;
  if (document.documentElement.scrollTop > threshold) {
    header
      .querySelectorAll(".navbar")
      .forEach((header) => header.classList.add("header-small"));
  } else if (document.documentElement.scrollTop < threshold / 2) {
    header
      .querySelectorAll(".navbar")
      .forEach((header) => header.classList.remove("header-small"));
  }
});

document.addEventListener("turbo:load", function () {
  const loginModal = document.getElementById("loginModal");
  if (loginModal) {
    loginModal.addEventListener("shown.bs.modal", () => {
      loginModal.querySelector("#login_modal_username_email").focus();
    });
  }

  const pin = document.getElementById("add-new-quick-access");
  if (pin) {
    pin.addEventListener("click", () => {
      // Get window title and path
      let title = document.title.split("|").at(0).trim();
      // A page whose own address cannot be visited names the one to save.
      const named = pin.dataset.path;
      let path = named || window.location.pathname;
      // Send request to server
      fetch("/quick_access_links/create", {
        method: "POST",
        headers: csrfHeaders({
          "Content-Type": "application/json",
          accept: "application/json",
        }),
        body: JSON.stringify({
          name: title,
          path: path,
        }),
      }).then(() => {
        Turbo.visit(named || window.location.href);
      });
    });
  }
});
