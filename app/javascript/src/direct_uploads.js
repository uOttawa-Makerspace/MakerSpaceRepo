import "@rails/actiontext";
import * as ActiveStorage from "@rails/activestorage";
ActiveStorage.start();

// Why a file pasted into the trix editor is refused, or null when it is taken
function pastedFileRefusal(file) {
  if (!file.type.startsWith("image/")) return "Only images can be attached";
  if (file.size > 5 * 1024 * 1024) return "Image must be under 5MB";
  return null;
}

// For when images get pasted into the trix editor
document.addEventListener("trix-file-accept", (e) => {
  const refusal = pastedFileRefusal(e.file);
  if (!refusal) return;
  e.preventDefault();
  alert(refusal);
});

document.addEventListener("trix-attachment-add", (e) => {
  const { attachment } = e;
  if (attachment.file) {
    console.log("Uploading:", attachment.file.name);
  }
});

// Direct Upload Event Handlers with Bootstrap Progress Bars

// Video fields some upload forms show; hidden once an upload begins
const VIDEO_FIELDS = ["video", "video-label", "video-2", "video-label-2"];

// The submit buttons of the form holding the upload's input, if any
function submitButtons(target) {
  const form = target.closest("form");
  if (!form) return [];
  return form.querySelectorAll("input[type=submit], button[type=submit]");
}

addEventListener("direct-upload:initialize", (event) => {
  const { target, detail } = event;
  const { id, file } = detail;

  VIDEO_FIELDS.forEach((fieldId) =>
    document.getElementById(fieldId)?.classList.add("d-none"),
  );

  // Disable form submit buttons while uploading
  submitButtons(target).forEach((btn) => {
    btn.disabled = true;
    btn.dataset.originalText = btn.innerHTML || btn.value;
    btn.innerHTML =
      '<i class="fa fa-spinner fa-spin me-1"></i> Uploading package to storage...';
  });

  // Insert Bootstrap progress bar directly below the input
  target.insertAdjacentHTML(
    "afterend",
    `
    <div id="direct-upload-${id}" class="direct-upload my-2 p-2 border rounded bg-body-tertiary">
      <div class="d-flex justify-content-between small mb-1">
        <span class="direct-upload__filename fw-bold text-truncate" style="max-width: 80%;"></span>
        <span id="direct-upload-percent-${id}" class="text-muted">0%</span>
      </div>
      <div class="progress" style="height: 10px;">
        <div id="direct-upload-progress-${id}" class="progress-bar progress-bar-striped progress-bar-animated bg-primary" role="progressbar" style="width: 0%"></div>
      </div>
    </div>
  `,
  );
  document
    .getElementById(`direct-upload-${id}`)
    .querySelector(".direct-upload__filename").textContent = file.name;
});

addEventListener("direct-upload:start", (event) => {
  const { id } = event.detail;
  const element = document.getElementById(`direct-upload-${id}`);
  if (element) element.classList.remove("direct-upload--pending");
});

addEventListener("direct-upload:progress", (event) => {
  const { id, progress } = event.detail;
  const progressElement = document.getElementById(
    `direct-upload-progress-${id}`,
  );
  const percentElement = document.getElementById(`direct-upload-percent-${id}`);
  if (progressElement) progressElement.style.width = `${progress}%`;
  if (percentElement) percentElement.textContent = `${Math.round(progress)}%`;
});

// The message names the uploaded file, so it is added as text, never as markup.
const errorLine = (message) => {
  const line = document.createElement("div");
  line.className = "text-danger small";
  const icon = document.createElement("i");
  icon.className = "fa fa-exclamation-triangle";
  line.append(icon, ` Direct upload failed: ${message}`);
  return line;
};

addEventListener("direct-upload:error", (event) => {
  event.preventDefault();
  const { id, error } = event.detail;
  const element = document.getElementById(`direct-upload-${id}`);
  if (element) {
    element.classList.add("border-danger");
    element.replaceChildren(errorLine(error));
  }
  submitButtons(event.target).forEach((btn) => {
    btn.disabled = false;
    if (btn.dataset.originalText) btn.innerHTML = btn.dataset.originalText;
  });
});

addEventListener("direct-upload:end", (event) => {
  const { id } = event.detail;
  const progressElement = document.getElementById(
    `direct-upload-progress-${id}`,
  );
  const percentElement = document.getElementById(`direct-upload-percent-${id}`);
  if (progressElement) {
    progressElement.classList.remove("progress-bar-animated");
    progressElement.classList.add("bg-success");
  }
  if (percentElement) percentElement.textContent = "Uploaded! Saving...";

  submitButtons(event.target).forEach((btn) => {
    btn.innerHTML =
      '<i class="fa fa-spinner fa-spin me-1"></i> Saving module...';
  });
});
