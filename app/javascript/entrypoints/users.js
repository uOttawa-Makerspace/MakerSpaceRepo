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

// Puts each tab's link in the address when it is clicked and, when asked,
// opens the tab the address names.
function bindTabLinks(container, opensFromAddress) {
  container.querySelectorAll(".nav-link").forEach((link) => {
    link.addEventListener("click", () => {
      showInAddress(link.getAttribute("href"));
    });
    if (opensFromAddress && link.getAttribute("href") == window.location.hash) {
      link.click();
    }
  });
}

function bindAdminSubTabs() {
  const adminTabPane = document.getElementById("adminTabPane");
  if (adminTabPane) bindTabLinks(adminTabPane, true);
}

// Opens the outer admin tab and keeps the admin sub tab in the address.
function openAdminTab(adminTab) {
  const subTabHash = window.location.hash;
  adminTab.click();
  showInAddress(subTabHash);
}

// Only links within #myTab open from the address: a hash must not click any
// link on the page.
function bindProfileTabs() {
  const profileTablist = document.getElementById("myTab");
  if (!profileTablist) return;

  // The admin tab is there for admins only.
  const adminTab = profileTablist.querySelector("#admin-tab");
  if (adminTab) bindAdminSubTabs();

  // An "#admin-..." address names an admin sub tab, inside the admin tab.
  const adminAddress = window.location.hash.startsWith("#admin-");
  bindTabLinks(profileTablist, !adminAddress);
  if (adminAddress && adminTab) openAdminTab(adminTab);
}

// A checked control shows and enables the element its data-show names, or
// hides and disables the one its data-hide names.
function applyShowHide(control) {
  if (!control.checked) return;
  const selector =
    control.getAttribute("data-show") || control.getAttribute("data-hide");
  const target = document.querySelector(selector);
  if (!target) return;
  const show = control.hasAttribute("data-show");
  target.style.display = show ? "block" : "none";
  target.disabled = !show;
}

// A control checked on load sends its change event, so every listener on it runs.
function bindShowHideControls() {
  document.querySelectorAll("[data-show], [data-hide]").forEach((control) => {
    control.addEventListener("change", () => applyShowHide(control));
    if (control.checked) control.dispatchEvent(new Event("change"));
  });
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

function showKeyCertUploaded(inputId) {
  document.getElementById(inputId + "_show").style.display = "none";
  document.getElementById(inputId + "_hide").style.display = "block";
}

// Sends a chosen PDF to the key certification form's address under the
// input's id; any other file, or none, is refused with an alert.
function uploadKeyCert(fileInput) {
  const form = document.getElementById(fileInput.id + "_form");
  const uploadedFile = fileInput.files[0];
  const url = form.getAttribute("action");
  if (uploadedFile?.type !== "application/pdf") {
    alert("Please attach a pdf file only");
    return;
  }

  const formData = new FormData();
  formData.append(fileInput.id, uploadedFile);
  requestJson(url, {
    method: "PATCH",
    headers: csrfHeaders({ Accept: "application/json" }),
    body: formData,
  })
    .then(() => showKeyCertUploaded(fileInput.id))
    .catch(reportFailure);
}

function bindKeyCertUploads() {
  document.querySelectorAll(".key-cert-file").forEach((fileInput) => {
    fileInput.addEventListener("change", () => uploadKeyCert(fileInput));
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
