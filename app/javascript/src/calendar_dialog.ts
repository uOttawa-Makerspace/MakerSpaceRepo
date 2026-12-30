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

// A dialog sends one form at a time, until the answer is drawn. Turbo switches the
// button on again before that, with the filled form still there, and a second
// press would store a new entry twice. A refusal shown in the dialog, a request
// that ends in no stream to draw and the hiding of the dialog end the wait.
export function sendOnce(dialog: HTMLElement) {
  let sending = false;
  const release = () => (sending = false);
  dialog.addEventListener("submit", (event) => {
    if (sending) event.preventDefault();
  });
  dialog.addEventListener("turbo:submit-start", () => (sending = true));
  dialog.addEventListener("turbo:submit-end", (event) => {
    if (!answeredByStream((event as CustomEvent<Answer>).detail)) release();
  });
  dialog.addEventListener("hidden.bs.modal", release);
  const refusal = dialog.querySelector("#calendar_dialog_alert")!;
  new MutationObserver((changes) => {
    if (changes.some((change) => change.addedNodes.length)) release();
  }).observe(refusal, { childList: true });
}

interface Answer {
  success?: boolean;
  fetchResponse?: { contentType: string };
}

const answeredByStream = ({ success, fetchResponse }: Answer) =>
  success &&
  fetchResponse?.contentType.startsWith("text/vnd.turbo-stream.html");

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
