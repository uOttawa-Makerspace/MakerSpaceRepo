import DataTable from "datatables.net-bs5";
import { Modal } from "bootstrap";
import type TomSelect from "tom-select";
import { staffDashboardChannelConnection } from "../channels/staff_dashboard_channel";
import { oncePerElement } from "../src/on_page.js";

// What StaffDashboardChannel.send_tap_in broadcasts.
interface TappedUser {
  username: string;
  name: string;
  id: number;
  email: string | null;
  certification: (string | null)[];
  membership: boolean;
  expiration_date: string | null;
  is_student: boolean;
  signed_sheet: boolean;
}
interface DashboardMessage {
  add_user?: TappedUser;
}

let notifyModal: Modal | null = null;
let modalClicked = false;
let autoHideTimer: ReturnType<typeof setTimeout> | null = null;

// The popup's listeners, bound once per popup element however often it is shown.
const bindModalListeners = oncePerElement((modalEl: HTMLElement) => {
  const progressBar = document.getElementById("outer-progress-bar");

  modalEl.addEventListener("click", () => {
    modalClicked = true;
    progressBar?.classList.add("fading-progress-bar");
  });

  modalEl.addEventListener("hidden.bs.modal", () => {
    progressBar?.classList.remove("fading-progress-bar");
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
  if (!modalClicked) notifyModal!.hide();
}

function popupSwitchedOff() {
  return (
    document.querySelector<HTMLInputElement>("input#popup_enabled")?.checked ===
    false
  );
}

function typingInUserSearch() {
  const search = document.querySelector<HTMLSelectElement & TomSelect["input"]>(
    "#user_dashboard_select",
  )?.tomselect;
  return Boolean(search?.isOpen) && search!.inputValue() !== "";
}

function isNotificationDisabled() {
  return popupSwitchedOff() || typingInUserSearch();
}

async function refreshCapacity() {
  const el = document.querySelector(".max_capacity_alert");
  if (!el) return;

  try {
    // A GET: no CSRF token (tokens go on non-GET requests only, src/csrf.ts).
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
function withElement(id: string, change: (el: HTMLElement) => void) {
  const el = document.getElementById(id);
  if (el) change(el);
}

function setText(id: string, text: string) {
  withElement(id, (el) => (el.innerText = text));
}

// Shows one of two elements, by whether on is truthy.
function showEither(idWhenOn: string, idWhenOff: string, on: boolean) {
  withElement(idWhenOn, (el) => (el.style.display = on ? "block" : "none"));
  withElement(idWhenOff, (el) => (el.style.display = on ? "none" : "block"));
}

function showCertifications(names: (string | null)[]) {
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

function fillPopup(user: TappedUser) {
  setText("sign-in-username", user.username || "");
  withElement(
    "sign-in-profile-link",
    (el) => ((el as HTMLAnchorElement).href = user.username || "#"),
  );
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

function userTapIn(user: TappedUser) {
  if (isNotificationDisabled()) return;

  const modalInstance = setupModal();
  if (!modalInstance) return;

  document
    .getElementById("signin-progress-bar")
    ?.classList.add("moving-progress-bar");
  fillPopup(user);
  redrawSignedInTable();

  modalClicked = false;
  modalInstance.show();
  clearTimeout(autoHideTimer as ReturnType<typeof setTimeout>);
  autoHideTimer = setTimeout(hideModal, 6000);
}

// Writes the chosen file's name into the element after the upload field.
function showChosenFileName(event: Event) {
  const file = (
    document.getElementById("excel-input") as HTMLInputElement | null
  )?.files?.[0];
  const label = (event.target as HTMLElement)
    .nextElementSibling as HTMLElement | null;
  if (file && label) label.innerText = file.name;
}

function onDashboardMessage(data: DashboardMessage | null | undefined) {
  if (data?.add_user) userTapIn(data.add_user);
}

document.addEventListener("turbo:load", () => {
  setupModal();
  refreshCapacity();
  document
    .querySelector(".form-control-input-excel")
    ?.addEventListener("change", showChosenFileName);
  // the channel's messages are the server's broadcasts
  staffDashboardChannelConnection(
    onDashboardMessage as (data: unknown) => void,
  );
});
