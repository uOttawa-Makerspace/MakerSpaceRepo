import { csrfHeaders } from "../src/csrf";
import { reportFailure, requestJson } from "../src/request_error";

// Puts a tab in the address without moving the page. Assigning location.hash
// is a fragment navigation: the page scrolls (smoothly, as Bootstrap asks) to
// the tab pane, so what is under the pointer moves just after a tab opens and
// the next click can land on another control. The new history entry carries no
// state, like the one a hash assignment makes, so Turbo leaves Back alone.
function showInAddress(hash: string | null) {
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
function bindTabLinks(container: Element, opensFromAddress: boolean) {
  container.querySelectorAll<HTMLElement>(".nav-link").forEach((link) => {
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
function openAdminTab(adminTab: HTMLElement) {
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
  const adminTab = profileTablist.querySelector<HTMLElement>("#admin-tab");
  if (adminTab) bindAdminSubTabs();

  // An "#admin-..." address names an admin sub tab, inside the admin tab.
  const adminAddress = window.location.hash.startsWith("#admin-");
  bindTabLinks(profileTablist, !adminAddress);
  if (adminAddress && adminTab) openAdminTab(adminTab);
}

// A checked control shows and enables the element its data-show names, or
// hides and disables the one its data-hide names.
function applyShowHide(control: HTMLInputElement) {
  if (!control.checked) return;
  const selector =
    control.getAttribute("data-show") || control.getAttribute("data-hide");
  // not every element has disabled: setting it then changes nothing
  const target = document.querySelector<HTMLElement & { disabled?: boolean }>(
    selector!,
  );
  if (!target) return;
  const show = control.hasAttribute("data-show");
  target.style.display = show ? "block" : "none";
  target.disabled = !show;
}

// A control checked on load sends its change event, so every listener on it runs.
function bindShowHideControls() {
  document
    .querySelectorAll<HTMLInputElement>("[data-show], [data-hide]")
    .forEach((control) => {
      control.addEventListener("change", () => applyShowHide(control));
      if (control.checked) control.dispatchEvent(new Event("change"));
    });
}

function bindRoleButtons() {
  const staffSpaceChanger = document.getElementById("staff-space-changer");
  if (!staffSpaceChanger) return;

  document.querySelectorAll<HTMLElement>(".role-button").forEach((button) => {
    // A regular user has no staff spaces to change.
    button.addEventListener("click", (e) => {
      const regularUser =
        (e.target as HTMLInputElement).value === "regular_user";
      staffSpaceChanger.style.display = regularUser ? "none" : "block";
    });
  });
}

function showKeyCertUploaded(inputId: string) {
  document.getElementById(inputId + "_show")!.style.display = "none";
  document.getElementById(inputId + "_hide")!.style.display = "block";
}

// Sends a chosen PDF to the key certification form's address under the
// input's id; any other file, or none, is refused with an alert.
function uploadKeyCert(fileInput: HTMLInputElement) {
  const form = document.getElementById(fileInput.id + "_form")!;
  const uploadedFile = fileInput.files![0];
  const url = form.getAttribute("action") as string;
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
  document
    .querySelectorAll<HTMLInputElement>(".key-cert-file")
    .forEach((fileInput) => {
      fileInput.addEventListener("change", () => uploadKeyCert(fileInput));
    });
}

// The save under way for each user's row of space boxes.
const spaceSaves = new WeakMap<Element, Promise<void>>();

// A box's defaultChecked is what is stored for it, as far as the page knows.
function setStored(boxes: HTMLInputElement[], checked: HTMLInputElement[]) {
  boxes.forEach((box) => {
    box.defaultChecked = checked.includes(box);
  });
}

function showStored(boxes: HTMLInputElement[]) {
  boxes.forEach((box) => {
    box.checked = box.defaultChecked;
  });
}

function sendUserSpaces(userId: string, spaces: (string | undefined)[]) {
  return requestJson("/admin/users/set_role/", {
    method: "PATCH",
    headers: csrfHeaders({
      Accept: "application/json",
      "Content-Type": "application/json",
    }),
    body: JSON.stringify({ user_ids: [userId], spaces: { [userId]: spaces } }),
  });
}

// Saves the spaces checked beside the changed box as the user's spaces. Saves of one row go one at a
// time, in the order of the clicks; once the last is answered, the boxes show what is stored.
// A save still waiting for its turn is not sent if the page is left, and an answer that never comes
// counts as a refusal.
function saveUserSpaces(box: HTMLInputElement) {
  const userId = box.dataset.userId!;
  const row = box.parentElement!;
  const boxes = [
    ...row.querySelectorAll<HTMLInputElement>("input.set-user-space-button"),
  ];
  const checked = boxes.filter((other) => other.checked);
  const spaces = checked.map((other) => other.dataset.spaceId);
  const send = () =>
    sendUserSpaces(userId, spaces)
      .then(() => setStored(boxes, checked))
      .catch(reportFailure);
  const previous = spaceSaves.get(row);
  const save: Promise<void> = (previous ? previous.then(send) : send()).then(
    () => {
      if (spaceSaves.get(row) !== save) return;
      spaceSaves.delete(row);
      showStored(boxes);
    },
  );
  spaceSaves.set(row, save);
}

function bindUserSpaceButtons() {
  document
    .querySelectorAll<HTMLInputElement>("input.set-user-space-button")
    .forEach((box) => {
      box.addEventListener("change", () => saveUserSpaces(box));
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
