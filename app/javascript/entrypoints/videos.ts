window.setProficientProject = function () {
  var proficient_project_id = (
    document.getElementById("select_proficient_id") as HTMLSelectElement
  ).value;
  document.getElementById("proficient_project")!.textContent =
    "Proficient Project id chosen: " + proficient_project_id;
  check_proficient_project(proficient_project_id);
};

window.check_proficient_project = function (proficient_project_id) {
  if (proficient_project_id.length === 0) {
    document.getElementById("choose_video")!.classList.add("d-none");
  } else {
    document.getElementById("choose_video")!.classList.remove("d-none");
  }
};

window.fetch_attachment_name = function () {
  var file_input = document.getElementById("video") as HTMLInputElement;
  var filename = file_input.value;
  document.getElementById("video-name")!.textContent = filename;
};

window.setLearningModule = function () {
  var learning_module_id = (
    document.getElementById("select_module_id") as HTMLSelectElement
  ).value;
  document.getElementById("learning_module")!.textContent =
    "Learning Module id chosen: " + learning_module_id;
  check_learning_module(learning_module_id);
};

window.check_learning_module = function (learning_module_id) {
  if (learning_module_id.length === 0) {
    document.getElementById("choose_video_2")!.classList.add("d-none");
  } else {
    document.getElementById("choose_video_2")!.classList.remove("d-none");
  }
};

window.fetch_attachment_name_2 = function () {
  var file_input = document.getElementById("video-2") as HTMLInputElement;
  var filename = file_input.value;
  document.getElementById("video-name-2")!.textContent = filename;
};
