import { oncePerElement } from "./on_page.js";

// Adds a copy of the add button's input row after the rows, with an empty
// input and, in place of the add button, a button that removes the row. The
// remove button has no id, so the add button stays the only element with its
// id, and it is labelled with the add button's data-remove-label when it has
// one.
export function addInputRow(addButton: HTMLElement): Element {
  const row = addButton.parentElement!;
  const copy = row.cloneNode(true) as HTMLElement;
  // A multiple file field of a form builder has a hidden field before it.
  copy.querySelector<HTMLInputElement>('input:not([type="hidden"])')!.value =
    null!;
  const remove = copy.querySelector("button")!;
  remove.removeAttribute("id");
  const label = addButton.dataset.removeLabel;
  if (label) remove.setAttribute("aria-label", label);
  remove.className = "btn btn-danger";
  remove.children[0].className = "fa-solid fa-trash-can";
  row.parentElement!.appendChild(copy);
  return remove;
}

// The add button of a file or photo input: each click adds another input row
// with a button that removes it.
const bindAddInputRow = oncePerElement((addButton: HTMLElement) =>
  addButton.addEventListener("click", () => addInputRow(addButton)),
);

// The remove buttons of the added input rows, listened to on the rows' parent,
// so the rows of a page Turbo restores from its cache can be removed too.
const bindRemoveInputRow = oncePerElement((rows: HTMLElement) =>
  rows.addEventListener("click", (event) => {
    const remove = (event.target as Element).closest(
      ".input-group > .btn-danger",
    );
    if (remove && rows.contains(remove)) remove.parentElement!.remove();
  }),
);

// Binds the add button of a file or photo input and the remove buttons of the
// rows it adds. A missing add button is skipped.
export function bindInputRows(addButton: HTMLElement | null) {
  bindAddInputRow(addButton);
  bindRemoveInputRow(addButton?.parentElement!.parentElement);
}
