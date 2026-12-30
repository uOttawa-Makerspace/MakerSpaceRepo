// app/javascript/entrypoints/locker_admin.ts
document.addEventListener("turbo:load", () => {
  // Indefinite checkbox logic
  const indefiniteCheckboxes = document.querySelectorAll<HTMLInputElement>(
    "input[data-indefinite-target]",
  );
  indefiniteCheckboxes.forEach((check) => {
    const targetId = check.dataset.indefiniteTarget!;
    const target = document.getElementById(targetId) as HTMLInputElement | null;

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
