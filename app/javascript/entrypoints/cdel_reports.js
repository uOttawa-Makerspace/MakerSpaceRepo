document.addEventListener("turbo:load", () => {
  function refreshFieldsets(e) {
    // Disable all fieldsets
    document.querySelectorAll("fieldset.date-fieldset").forEach((i) => {
      i.setAttribute("hidden", "");
      i.setAttribute("disabled", "");
    });
    let showFieldset = document.querySelector(e.target.dataset.show);
    showFieldset.removeAttribute("hidden");
    showFieldset.removeAttribute("disabled");
  }

  // Attach events
  const dateFormat = document.querySelector("#CSVDumpForm").date_format;
  for (let i = 0; i < dateFormat.length; i++) {
    dateFormat[i].addEventListener("change", (e) => refreshFieldsets(e));
  }
});
