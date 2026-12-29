/* Common helper attributes for form elements */

/**
 * @param {string | undefined} selector
 * @param {boolean} hidden
 */
function setHidden(selector, hidden) {
  if (!selector) return;
  document.querySelectorAll(selector).forEach((target) => {
    /** @type {HTMLElement} */ (target).hidden = hidden;
  });
}

// data-show shows what it names while its control is checked, data-hide hides
// it. Each control also says so when the page loads, the unpicked ones first:
// the picked one has the last word on an element that several name.
function bindVisibility() {
  const options = /** @type {HTMLInputElement[]} */ ([
    ...new Set([
      ...document.querySelectorAll("[data-show]"),
      ...document.querySelectorAll("[data-hide]"),
    ]),
  ]);
  options.forEach((option) => {
    option.addEventListener("change", () => {
      setHidden(option.dataset.show, !option.checked);
      setHidden(option.dataset.hide, option.checked);
    });
  });
  options
    .sort((a, b) => Number(a.checked) - Number(b.checked))
    .forEach((option) => option.dispatchEvent(new Event("change")));
}

document.addEventListener("turbo:load", function () {
  // Hide and show fields based on checked value of button
  /** @type {NodeListOf<HTMLInputElement>} */ (
    document.querySelectorAll("[data-toggles]")
  ).forEach((optionElement) => {
    // When a button changes value
    optionElement.addEventListener("change", function () {
      // Get all elements to hide if checked
      document
        .querySelectorAll(optionElement.dataset.toggles)
        .forEach((target) => {
          target.toggleAttribute("hidden", !optionElement.checked);
        });
    });

    optionElement.dispatchEvent(new Event("change"));
  });

  bindVisibility();

  document
    .querySelectorAll("[data-disable-on-select]")
    .forEach((optionElement) => {
      optionElement.addEventListener("change", function () {
        document
          .querySelectorAll(optionElement.dataset.disableOnSelect)
          .forEach((target) => {
            target.disabled = optionElement.checked;
          });
      });
    });

  document
    .querySelectorAll("[data-enable-on-select]")
    .forEach((optionElement) => {
      optionElement.addEventListener("change", function () {
        document
          .querySelectorAll(optionElement.dataset.enableOnSelect)
          .forEach((target) => {
            target.disabled = !optionElement.checked;
          });
      });
    });
});
