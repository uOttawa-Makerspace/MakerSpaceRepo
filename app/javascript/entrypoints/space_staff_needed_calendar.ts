import { addTemplateRow } from "../src/template_row";

function bindDelete(button: Element) {
  button.addEventListener("click", () => button.parentElement!.remove());
}

document.addEventListener("DOMContentLoaded", () => {
  [...document.getElementsByClassName("snc-delete-button")].forEach(bindDelete);

  document.getElementById("new-snc")!.addEventListener("click", () => {
    bindDelete(addTemplateRow().querySelector("button")!);
  });
});
