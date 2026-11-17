import "datatables.net-bs5/css/dataTables.bootstrap5.min.css";

document.addEventListener("turbo:load", () => {
  // For user facing locker request form
  let requestedAsSelect = document.getElementById("locker_rental_requested_as");
  let repoSelect = document.getElementById("repo-select");
  if (requestedAsSelect && repoSelect) {
    requestedAsSelect.addEventListener("change", function (evt) {
      if (evt.target.value === "student") {
        repoSelect.hidden = false;
        repoSelect.removeAttribute("disabled");
      } else {
        repoSelect.hidden = true;
        repoSelect.setAttribute("disabled", "");
      }
    });
    requestedAsSelect.dispatchEvent(new Event("change"));
  }
});
