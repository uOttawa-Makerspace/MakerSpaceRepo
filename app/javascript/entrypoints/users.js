import { csrfHeaders } from "../src/csrf";
import { reportFailure, requestJson } from "../src/request_error";

// Puts a tab in the address without moving the page. Assigning location.hash
// is a fragment navigation: the page scrolls (smoothly, as Bootstrap asks) to
// the tab pane, so what is under the pointer moves just after a tab opens and
// the next click can land on another control. The new history entry carries no
// state, like the one a hash assignment makes, so Turbo leaves Back alone.
function showInAddress(hash) {
  if (window.location.hash !== hash) window.history.pushState(null, "", hash);
}

let prev_anchor = "";
document.addEventListener("turbo:submit-start", function () {
  prev_anchor = window.location.hash;
});

function restorePreviousAnchor() {
  if (prev_anchor) {
    showInAddress(prev_anchor);
    prev_anchor = "";
  }
}

function bindAdminSubTabs() {
  const adminTabPane = document.getElementById("adminTabPane");
  if (!adminTabPane) return;

  // Get all admin sub tabs
  adminTabPane.querySelectorAll(".nav-link").forEach((el) => {
    // on click, change hash
    el.addEventListener("click", (ev) => {
      showInAddress(el.getAttribute("href"));
    });

    // If hash linking to this tab, click
    if (window.location.hash == el.getAttribute("href")) {
      el.click();
    }
  });
}

// Opens the outer admin tab and keeps the admin sub tab in the address.
function openAdminTab(adminTab) {
  const subTabHash = window.location.hash;
  adminTab.click();
  showInAddress(subTabHash);
}

function bindProfileTabs() {
  // Find hash and manually click on load
  // this only finds links within the #myTab element
  // because having random links be clicked via a hash is a security nightmare
  const profileTablist = document.getElementById("myTab");
  if (!profileTablist) return;

  // Find admin tab, exists if user is an admin
  const adminTab = profileTablist.querySelector("#admin-tab");
  if (adminTab) bindAdminSubTabs();

  // An "#admin-..." address names an admin sub tab, inside the admin tab.
  const adminAddress = window.location.hash.startsWith("#admin-");
  profileTablist.querySelectorAll(".nav-link").forEach((el) => {
    // Add the hash on click on any outer tab
    el.addEventListener("click", (ev) => {
      showInAddress(el.getAttribute("href"));
    });
    if (!adminAddress && el.getAttribute("href") == window.location.hash) {
      el.click();
    }
  });
  if (adminAddress && adminTab) openAdminTab(adminTab);
}

function bindShowHideControls() {
  const elements = document.querySelectorAll("[data-show], [data-hide]");
  for (let i = 0; i < elements.length; i++) {
    elements[i].addEventListener("change", function () {
      const selector =
        this.getAttribute("data-show") || this.getAttribute("data-hide");
      const show = this.getAttribute("data-show") != null;
      const hide = this.getAttribute("data-hide") != null;
      if (!this.checked || !(show || hide)) return;

      const target = document.querySelector(selector);
      if (!target) return;
      target.style.display = show ? "block" : "none";
      target.disabled = !show;
    });

    if (elements[i].checked) {
      elements[i].dispatchEvent(new Event("change"));
    }
  }
}

function bindRoleButtons() {
  const staffSpaceChanger = document.getElementById("staff-space-changer");
  if (!staffSpaceChanger) return;

  document.querySelectorAll(".role-button").forEach((button) => {
    button.addEventListener("click", (e) => {
      if (e.target.value === "regular_user") {
        staffSpaceChanger.style.display = "none";
      } else {
        staffSpaceChanger.style.display = "block";
      }
    });
  });
}

function bindKeyCertUploads() {
  const fileInputs = document.querySelectorAll(".key-cert-file");
  fileInputs.forEach((fileInput) => {
    fileInput.addEventListener("change", (e) => {
      const form = document.getElementById(e.target.id + "_form");
      const uploadedFile = fileInput.files[0];
      const url = form.getAttribute("action");

      if (uploadedFile && uploadedFile.type === "application/pdf") {
        const formData = new FormData();
        formData.append(e.target.id, uploadedFile);

        requestJson(url, {
          method: "PATCH",
          headers: csrfHeaders({ Accept: "application/json" }),
          body: formData,
        })
          .then(() => {
            document.getElementById(e.target.id + "_show").style.display =
              "none";
            document.getElementById(e.target.id + "_hide").style.display =
              "block";
          })
          .catch(reportFailure);
      } else {
        alert("Please attach a pdf file only");
      }
    });
  });
}

function bindUserSpaceButtons() {
  document.querySelectorAll("input.set-user-space-button").forEach((i) => {
    i.addEventListener("change", (event) => {
      // Get total space list
      let space_list = [
        ...i.parentElement.querySelectorAll("input.set-user-space-button"),
      ].reduce(function (result, element) {
        if (element.checked) {
          result.push(element.dataset.spaceId);
        }
        return result;
      }, []);
      let body = { user_ids: [i.dataset.userId], spaces: {} };
      body["spaces"][i.dataset.userId] = space_list;
      fetch("/admin/users/set_role/", {
        method: "PATCH",
        headers: csrfHeaders({
          Accept: "application/json",
          "Content-Type": "application/json",
        }),
        body: JSON.stringify(body),
      });
    });
  });
}

document.addEventListener("turbo:load", function () {
  restorePreviousAnchor();
  bindProfileTabs();
  bindShowHideControls();
  bindRoleButtons();
  bindKeyCertUploads();
  bindUserSpaceButtons();
});
