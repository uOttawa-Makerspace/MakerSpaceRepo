// FILE INPUT FORM
document.addEventListener("DOMContentLoaded", () => {
  const fileInputContainer = document.getElementById("file-input-container");
  const newFileInputTemplate = document.getElementById("new-file-input");
  const addFileButton = document.getElementById("add-file-button");
  const required =
    fileInputContainer.querySelector('input[type="file"]').required;

  function updateDeleteButtons() {
    const inputs = fileInputContainer.querySelectorAll(".upload-file-input");
    inputs.forEach((div, index) => {
      const deleteBtn = div.querySelector(".delete-file-button");
      if (deleteBtn) {
        deleteBtn.style.display =
          required && inputs.length === 1 ? "none" : "inline-block";
      }
    });
  }

  function addDeleteEvent(button) {
    button.addEventListener("click", (e) => {
      const allInputs =
        fileInputContainer.querySelectorAll(".upload-file-input");
      if (required && allInputs.length === 1) return;
      e.target.closest(".upload-file-input").remove();
      updateDeleteButtons();
    });
  }

  // Setup existing delete buttons
  fileInputContainer
    .querySelectorAll(".delete-file-button")
    .forEach(addDeleteEvent);

  addFileButton.addEventListener("click", () => {
    const clone = newFileInputTemplate.cloneNode(true);
    clone.removeAttribute("id");
    clone.style.display = "flex";

    const input = clone.querySelector('input[type="file"]');
    input.required = false;
    input.multiple = false;
    input.value = "";

    const deleteBtn = clone.querySelector(".delete-file-button");
    addDeleteEvent(deleteBtn);

    fileInputContainer.appendChild(clone);
    updateDeleteButtons();
  });

  updateDeleteButtons();
});

// HANDLE INITAL SERVICE SELECTION
// A service group's accordion header, and its description, shown as chosen or not.
function markHeader(header, selected) {
  header.classList.toggle("text-primary", selected);
  header.classList.toggle("fw-bold", selected);
  const desc = header.querySelector("p");
  if (!desc) return;
  desc.classList.toggle("text-primary", selected);
  desc.classList.toggle("text-muted", !selected);
}

function highlightGroup(serviceGroup) {
  const header = document.querySelector(
    `.accordion-button[data-service-group="${serviceGroup}"]`,
  );
  if (header) markHeader(header, true);
}

// A custom choice clears the other groups' custom names, keeping its own
function clearOtherCustomNames(serviceGroup) {
  document.querySelectorAll(".service-name-field").forEach((field) => {
    if (field.dataset.serviceGroup !== serviceGroup) field.value = "";
  });
}

document.addEventListener("DOMContentLoaded", () => {
  const accordionButtons = document.querySelectorAll(".accordion-button");

  document.querySelectorAll(".service-radio").forEach((radio) => {
    radio.addEventListener("change", () => {
      const serviceGroup = radio.dataset.serviceGroup;
      accordionButtons.forEach((btn) => markHeader(btn, false));
      highlightGroup(serviceGroup);
      if (radio.value === "custom") clearOtherCustomNames(serviceGroup);
    });
  });

  const checked = document.querySelector(".service-radio:checked");
  if (checked) highlightGroup(checked.dataset.serviceGroup);
});
