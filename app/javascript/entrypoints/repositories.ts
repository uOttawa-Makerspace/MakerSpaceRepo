import "../src/file_upload.js";

window.showPass = function () {
  document.getElementById("pass")!.style.display = "block";
};

window.hidePass = function () {
  if (document.getElementById("change_pass"))
    document.getElementById("change_pass")!.style.display = "none";
  if (document.getElementById("pass"))
    document.getElementById("pass")!.style.display = "none";
};
