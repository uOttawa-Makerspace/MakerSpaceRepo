window.populateMessageModal = function (element) {
  //console.log(element.dataset.username + ' / ' + element.dataset.printerNumber)
  const user_select = document.getElementById(
    "print_failed_message_username",
  )?.tomselect;
  if (user_select) {
    user_select.clearOptions(); // Clear prev options
    user_select.clear(true); // Clear prev value
    if (element.dataset.username) {
      user_select.addOption({
        id: element.dataset.username,
        name: element.dataset.username,
      }); // Add our username manually
      user_select.setValue(element.dataset.username); // Set that username
    }
  }

  document.getElementById("printerNumberSelect").value =
    element.dataset.printerNumber; // printers are already loaded - this isn't a tomselect i think
  document.getElementById("print_failed_message_staff_notes").value = "";
};
document.querySelectorAll(".print-failed-button").forEach((e) => {
  e.addEventListener("click", (event) => populateMessageModal(event.target));
});
