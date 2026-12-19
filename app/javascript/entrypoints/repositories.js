import "../src/file_upload.js";

window.showPass = function () {
  document.getElementById("pass").style.display = "block";
};

window.hidePass = function () {
  if (document.getElementById("change_pass"))
    document.getElementById("change_pass").style.display = "none";
  if (document.getElementById("pass"))
    document.getElementById("pass").style.display = "none";
};
window.togglePass = function () {
  // dont think this is used
  var x = document.getElementById("password_repo_field");
  if (x.style.display === "none") {
    x.style.display = "block";
  } else {
    x.style.display = "none";
  }
};
