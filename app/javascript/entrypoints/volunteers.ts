import { flatpickrOptions } from "../src/page_locale.js";
import "flatpickr";

document.addEventListener("turbo:load", function () {
  // Datepickers
  const timeOptions = { enableTime: true, time_24hr: true };
  flatpickr("#datepicker_start", flatpickrOptions(document, timeOptions));
  flatpickr("#datepicker_end", flatpickrOptions(document, timeOptions));
});
