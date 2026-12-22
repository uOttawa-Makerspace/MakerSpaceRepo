import { oncePerElement, onEveryPageLoad } from "../src/on_page.js";

// A fieldset is disabled while any of the checkboxes it names is checked.
const bindToggledFieldset = oncePerElement((fields) => {
  // Fieldset gives checkboxes to listen to
  fields.dataset.toggledBy.split(" ").forEach((checkid) => {
    // Get the checkbox
    let check = document.querySelector(checkid);
    if (check) {
      check.addEventListener("change", () => {
        // Update the field
        fields.disabled = check.checked;
      });
      check.dispatchEvent(new Event("change"));
    }
  });
});

function attachToggleEvents(inputs) {
  inputs.forEach(bindToggledFieldset);
}

// The index of the next added block. The server's blocks count up from 0, so a
// time stamp never meets one of theirs.
let nextIndex = Date.now();

// The add button of the opening hours: each click adds an empty opening hour
// form, made from the page's template.
const bindAddOpeningHour = oncePerElement((addNewOpeningHourButton) =>
  addNewOpeningHourButton.addEventListener("click", () => {
    const block = document.createElement("div");
    // Replace the array index
    block.innerHTML = document
      .querySelector("#newOpeningHourSubForm")
      .innerHTML.replaceAll("CHILDINDEX", String(nextIndex++));
    document.querySelector("#openingHours").appendChild(block);
    // Attach events to the new form
    attachToggleEvents(block.querySelectorAll("fieldset[data-toggled-by]"));
  }),
);

onEveryPageLoad(() => {
  // Attach events to what's already on the page
  attachToggleEvents(document.querySelectorAll("fieldset[data-toggled-by]"));
  bindAddOpeningHour(document.querySelector("#addNewOpeningHour"));
});
