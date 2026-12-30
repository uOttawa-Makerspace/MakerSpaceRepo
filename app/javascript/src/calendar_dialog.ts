import { Modal } from "bootstrap";

// Closes a calendar dialog whose form was saved, without the question about
// unsaved changes that closing it by hand asks. Bootstrap ignores hide() while
// the dialog is still opening, so a dialog left open closes once it has opened.
export function closeSaved(dialog: HTMLElement) {
  dialog.dataset.saved = "true";
  Modal.getInstance(dialog)?.hide();
  delete dialog.dataset.saved;
  if (dialog.classList.contains("show"))
    dialog.addEventListener("shown.bs.modal", () => closeSaved(dialog), {
      once: true,
    });
}

// Shows or hides the message under a field; while shown it describes the field.
export function markWrong(
  field: HTMLElement,
  message: HTMLElement,
  wrong: boolean,
) {
  message.classList.toggle("d-none", !wrong);
  field.setAttribute("aria-invalid", String(wrong));
  if (wrong) field.setAttribute("aria-describedby", message.id);
  else field.removeAttribute("aria-describedby");
}

// The scope of a save is asked of a series alone: with the choices off, a save
// posts none.
export function offerScope(choices: HTMLInputElement[], offered: boolean) {
  choices.forEach((choice) => (choice.disabled = !offered));
}
