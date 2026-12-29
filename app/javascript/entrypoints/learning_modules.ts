import Sortable from "sortablejs";
import type { SortableEvent } from "sortablejs";
import { csrfHeaders } from "../src/csrf";
import { reportFailure, requestJson } from "../src/request_error";
import { oncePerElement, onEveryPageLoad } from "../src/on_page.js";

// A reorder switch makes its list of modules sortable while it is on, and
// saves the new order after each move.
const bindReorderSwitch = oncePerElement((reorderSwitch: HTMLInputElement) => {
  // Find order container
  const modules = document.querySelector<HTMLElement>(
    `[data-order-container='${reorderSwitch.dataset.order}']`,
  )!;
  // Attach sortable
  let sortable = new Sortable(modules, {
    sort: reorderSwitch.checked,
    handle: ".sort-handle",
    onEnd: (e: SortableEvent) => {
      requestJson("/learning_area/reorder", {
        method: "PUT",
        headers: csrfHeaders({
          Accept: "application/json",
          "Content-Type": "application/json",
        }),
        body: JSON.stringify({
          data: [...e.from.children].map((c) => (c as HTMLElement).dataset.id),
          format: "json",
        }),
      }).catch(reportFailure);
    },
  });

  reorderSwitch.addEventListener("change", (ev) => {
    sortable.option("sort", (ev.currentTarget as HTMLInputElement).checked);
    modules
      .querySelectorAll<HTMLElement>(".sort-handle")
      .forEach(
        (el) => (el.hidden = !(ev.currentTarget as HTMLInputElement).checked),
      );
  });
});

onEveryPageLoad(() => {
  document
    .querySelectorAll<HTMLInputElement>("[data-order]")
    .forEach(bindReorderSwitch);
});
