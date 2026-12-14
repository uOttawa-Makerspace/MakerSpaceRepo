import DataTable from "datatables.net-bs5";
import { Modal } from "bootstrap";
import { staffDashboardChannelConnection } from "../channels/staff_dashboard_channel";
import { oncePerElement } from "../src/on_page.js";

let notifyModal = null;
let modalClicked = false;
let autoHideTimer = null;

// The popup's listeners, bound once per popup element however often it is shown.
const bindModalListeners = oncePerElement((modalEl) => {
  const progressBar = document.getElementById("outer-progress-bar");

  modalEl.addEventListener("click", () => {
    modalClicked = true;
    if (progressBar) progressBar.classList.add("fading-progress-bar");
  });

  modalEl.addEventListener("hidden.bs.modal", () => {
    if (progressBar) progressBar.classList.remove("fading-progress-bar");
  });
});

function setupModal() {
  const modalEl = document.getElementById("signinModal");
  if (!modalEl) return null;

  notifyModal = Modal.getOrCreateInstance(modalEl);
  bindModalListeners(modalEl);
  return notifyModal;
}

// Only a popup that was shown has its timer running, so notifyModal is set.
function hideModal() {
  if (!modalClicked) notifyModal.hide();
}

function popupSwitchedOff() {
  return document.querySelector("input#popup_enabled")?.checked === false;
}

function typingInUserSearch() {
  const search = document.querySelector("#user_dashboard_select")?.tomselect;
  return Boolean(search?.isOpen) && search.inputValue() !== "";
}

function isNotificationDisabled() {
  return popupSwitchedOff() || typingInUserSearch();
}

async function refreshCapacity() {
  const el = document.querySelector(".max_capacity_alert");
  if (!el) return;

  try {
    // A GET: no CSRF token (tokens go on non-GET requests only, src/csrf.js).
    const response = await fetch("/staff_dashboard/refresh_capacity", {
      headers: {
        "X-Requested-With": "XMLHttpRequest",
        Accept: "text/html",
      },
    });
    if (response.ok) {
      el.innerHTML = await response.text();
    }
  } catch (error) {
    console.error("Failed to refresh capacity:", error);
  }
}

// The popup's fields are each optional: a missing one is skipped.
function withElement(id, change) {
  const el = document.getElementById(id);
  if (el) change(el);
}

function setText(id, text) {
  withElement(id, (el) => (el.innerText = text));
}

// Shows the first element and hides the second when shown is truthy, and the other way round.
function showEither(shownId, hiddenId, shown) {
  withElement(shownId, (el) => (el.style.display = shown ? "block" : "none"));
  withElement(hiddenId, (el) => (el.style.display = shown ? "none" : "block"));
}

function showCertifications(names) {
  const container = document.getElementById("sign-in-certifications");
  if (!container || !Array.isArray(names)) return;

  const wrapper = document.createElement("span");
  wrapper.className = "fs-4";
  names.forEach((name, index) => {
    if (index > 0) wrapper.append(" ");
    const badge = document.createElement("span");
    badge.className = "badge text-bg-light text-black-50";
    badge.textContent = name;
    wrapper.append(badge);
  });
  container.replaceChildren(wrapper);
}

function fillPopup(user) {
  setText("sign-in-username", user.username || "");
  withElement("sign-in-profile-link", (el) => (el.href = user.username || "#"));
  setText("sign-in-email", user.email || "");
  showEither("has-membership", "no-membership", user.membership);
  setText("sign-in-membership", `Active until ${user.expiration_date || ""}`);
  showEither("is-student", "not-student", user.is_student);
  showEither("signed-consent-form", "unsigned-consent-form", user.signed_sheet);
  showCertifications(user.certification);
}

function redrawSignedInTable() {
  const tableEl = document.querySelector("#signed-in-table");
  if (tableEl && DataTable.isDataTable(tableEl)) {
    new DataTable(tableEl).draw();
  }
}

function userTapIn(user) {
  if (isNotificationDisabled()) return;

  const modalInstance = setupModal();
  if (!modalInstance) return;

  withElement("signin-progress-bar", (bar) =>
    bar.classList.add("moving-progress-bar"),
  );
  fillPopup(user);
  redrawSignedInTable();

  modalClicked = false;
  modalInstance.show();
  clearTimeout(autoHideTimer);
  autoHideTimer = setTimeout(hideModal, 6000);
}

// Writes the chosen file's name into the element after the upload field.
function showChosenFileName(event) {
  const file = document.getElementById("excel-input")?.files?.[0];
  const label = event.target.nextElementSibling;
  if (file && label) label.innerText = file.name;
}

function onDashboardMessage(data) {
  if (data?.add_user) userTapIn(data.add_user);
}

document.addEventListener("turbo:load", () => {
  setupModal();
  refreshCapacity();
  document
    .querySelector(".form-control-input-excel")
    ?.addEventListener("change", showChosenFileName);
  staffDashboardChannelConnection(onDashboardMessage);
});
