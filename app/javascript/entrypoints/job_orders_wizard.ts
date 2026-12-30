// FILE INPUT FORM
document.addEventListener("DOMContentLoaded", () => {
  const fileInputContainer = document.getElementById("file-input-container")!;
  const newFileInputTemplate = document.getElementById("new-file-input")!;
  const addFileButton = document.getElementById("add-file-button")!;
  const required =
    fileInputContainer.querySelector<HTMLInputElement>(
      'input[type="file"]',
    )!.required;

  const rows = () =>
    fileInputContainer.querySelectorAll<HTMLElement>(".upload-file-input");
  // A required form always keeps its last file input.
  const keepsLastRow = () => required && rows().length === 1;

  function updateDeleteButtons() {
    const display = keepsLastRow() ? "none" : "inline-block";
    rows().forEach((row) => {
      const deleteBtn = row.querySelector<HTMLElement>(".delete-file-button");
      if (deleteBtn) deleteBtn.style.display = display;
    });
  }

  function addDeleteEvent(button: Element) {
    button.addEventListener("click", (e) => {
      if (keepsLastRow()) return;
      (e.target as Element).closest(".upload-file-input")!.remove();
      updateDeleteButtons();
    });
  }

  // Setup existing delete buttons
  fileInputContainer
    .querySelectorAll(".delete-file-button")
    .forEach(addDeleteEvent);

  addFileButton.addEventListener("click", () => {
    const clone = newFileInputTemplate.cloneNode(true) as HTMLElement;
    clone.removeAttribute("id");
    clone.style.display = "flex";

    const input = clone.querySelector<HTMLInputElement>('input[type="file"]')!;
    input.required = false;
    input.multiple = false;
    input.value = "";

    const deleteBtn = clone.querySelector(".delete-file-button")!;
    addDeleteEvent(deleteBtn);

    fileInputContainer.appendChild(clone);
    updateDeleteButtons();
  });

  updateDeleteButtons();
});

// HANDLE INITAL SERVICE SELECTION
// A service group's accordion header, and its description, shown as chosen or not.
function markHeader(header: Element, selected: boolean) {
  header.classList.toggle("text-primary", selected);
  header.classList.toggle("fw-bold", selected);
  const desc = header.querySelector("p");
  if (!desc) return;
  desc.classList.toggle("text-primary", selected);
  desc.classList.toggle("text-muted", !selected);
}

function highlightGroup(serviceGroup: string | undefined) {
  const header = document.querySelector(
    `.accordion-button[data-service-group="${serviceGroup}"]`,
  );
  if (header) markHeader(header, true);
}

// A custom choice clears the other groups' custom names, keeping its own
function clearOtherCustomNames(serviceGroup: string | undefined) {
  document
    .querySelectorAll<HTMLInputElement>(".service-name-field")
    .forEach((field) => {
      if (field.dataset.serviceGroup !== serviceGroup) field.value = "";
    });
}

document.addEventListener("DOMContentLoaded", () => {
  const accordionButtons = document.querySelectorAll(".accordion-button");

  document
    .querySelectorAll<HTMLInputElement>(".service-radio")
    .forEach((radio) => {
      radio.addEventListener("change", () => {
        const serviceGroup = radio.dataset.serviceGroup;
        accordionButtons.forEach((btn) => markHeader(btn, false));
        highlightGroup(serviceGroup);
        if (radio.value === "custom") clearOtherCustomNames(serviceGroup);
      });
    });

  const checked = document.querySelector<HTMLInputElement>(
    ".service-radio:checked",
  );
  if (checked) highlightGroup(checked.dataset.serviceGroup);
});
