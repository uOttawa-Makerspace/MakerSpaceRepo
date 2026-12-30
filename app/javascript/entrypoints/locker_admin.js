// app/javascript/locker_admin.js
document.addEventListener("turbo:load", () => {
  // Indefinite checkbox logic
  const indefiniteCheckboxes = document.querySelectorAll(
    "input[data-indefinite-target]",
  );
  indefiniteCheckboxes.forEach((check) => {
    const targetId = check.dataset.indefiniteTarget;
    const target = document.getElementById(targetId);

    if (target) {
      // Set initial state
      target.disabled = check.checked;

      check.addEventListener("change", function () {
        target.disabled = this.checked;
        if (this.checked) target.value = "";
      });
    }
  });
});
