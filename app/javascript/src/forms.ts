/* Common helper attributes for form elements */

function setHidden(selector: string | undefined, hidden: boolean) {
  if (!selector) return;
  document.querySelectorAll<HTMLElement>(selector).forEach((target) => {
    target.hidden = hidden;
  });
}

// data-show shows what it names while its control is checked, data-hide hides
// it.
function bindVisibility() {
  document
    .querySelectorAll<HTMLInputElement>("[data-show], [data-hide]")
    .forEach((option) => {
      option.addEventListener("change", () => {
        setHidden(option.dataset.show, !option.checked);
        setHidden(option.dataset.hide, option.checked);
      });
    });
}

// Each control says what it says when the page loads, once all are listened
// to: a browser that restores a form sends no change. The unpicked ones speak
// first, so the picked one has the last word on an element that several name.
function announceControls() {
  const controls = [
    ...new Set(
      ["show", "hide", "disable-on-select", "enable-on-select"].flatMap(
        (rule) => [
          ...document.querySelectorAll<HTMLInputElement>(`[data-${rule}]`),
        ],
      ),
    ),
  ];
  controls
    .sort((a, b) => Number(a.checked) - Number(b.checked))
    .forEach((control) => control.dispatchEvent(new Event("change")));
}

document.addEventListener("turbo:load", function () {
  bindVisibility();

  document
    .querySelectorAll<HTMLInputElement>("[data-disable-on-select]")
    .forEach((optionElement) => {
      optionElement.addEventListener("change", function () {
        document
          .querySelectorAll<HTMLInputElement>(
            optionElement.dataset.disableOnSelect!,
          )
          .forEach((target) => {
            target.disabled = optionElement.checked;
          });
      });
    });

  document
    .querySelectorAll<HTMLInputElement>("[data-enable-on-select]")
    .forEach((optionElement) => {
      optionElement.addEventListener("change", function () {
        document
          .querySelectorAll<HTMLInputElement>(
            optionElement.dataset.enableOnSelect!,
          )
          .forEach((target) => {
            target.disabled = !optionElement.checked;
          });
      });
    });

  announceControls();
});
