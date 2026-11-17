// app/javascript/entrypoints/volunteer_tasks.js
import { bindOnce } from "../src/bind_once.js";

function bindImageRemoval(el) {
  el.addEventListener("click", (e) => {
    e.preventDefault();
    e.stopPropagation();
    const deleteImagesInput = document.getElementById("deleteimages");
    if (deleteImagesInput) {
      deleteImagesInput.value += el.dataset.photoId + ",";
    }
    // The whole image card goes, not only the footer that holds the button.
    el.closest(".image-item")?.remove();
  });
}

function bindImageRemovals() {
  document
    .querySelectorAll(".image-remove")
    .forEach((el) => bindOnce(el, bindImageRemoval));
}

// The image removal buttons of the task form, on every page load.
document.addEventListener("turbo:load", bindImageRemovals);
