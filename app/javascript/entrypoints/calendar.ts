import { addEventClick } from "../src/calendar_helper";
import "../src/manage_calendar_events";
import "flatpickr";
import { flatpickrOptions } from "../src/page_locale.js";
import { csrfHeaders } from "../src/csrf";
import { onPageLoad } from "../src/on_page";
import { requestResult, resultError, showFailure } from "../src/request_error";

onPageLoad("#addEventButton", () => {
  document
    .getElementById("addEventButton")!
    .addEventListener("click", addEventClick);

  // Staff colors
  document
    .querySelectorAll(".staff_color_select")
    .forEach((input) =>
      input.addEventListener("change", (e) =>
        updateColor(
          (e.target as HTMLInputElement).dataset.user,
          (e.target as HTMLInputElement).value,
        ),
      ),
    );

  document.getElementById("refresh_calendar")!.addEventListener("click", () => {
    Turbo.visit(window.location, { action: "replace" });
  });
});

function updateColor(userId: string | undefined, color: string) {
  const notSaved = document.querySelector<HTMLElement>(
    "[data-color-not-saved]",
  )!.dataset.colorNotSaved!;

  requestResult(
    "/admin/calendar/update_color",
    {
      method: "POST",
      headers: csrfHeaders({
        Accept: "application/json",
        "Content-Type": "application/json",
      }),
      body: JSON.stringify({
        user_id: userId,
        color: color,
        format: "json",
      }),
    },
    "",
  )
    .then((result) => {
      if (result.ok) return;
      const reason = resultError(result, "").trim();
      showFailure([notSaved, reason].filter(Boolean).join(" "));
    })
    .catch(() => showFailure(notSaved));
}

/* For the event modal */
onPageLoad("#addEventButton", () => {
  flatpickr(
    "#source_range",
    flatpickrOptions(document, { mode: "range", dateFormat: "Y-m-d" }),
  );

  flatpickr(
    "#target_date",
    flatpickrOptions(document, { dateFormat: "Y-m-d" }),
  );
});
