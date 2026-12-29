import { bindInputRows } from "../src/input_rows.js";
import { oncePerElement, onEveryPageLoad } from "../src/on_page.js";
import "../src/file_upload.js";

const bindAddLink = oncePerElement((button: HTMLElement) =>
  button.addEventListener("click", function () {
    let listItem = document.createElement("li");
    let listDiv = document.createElement("div");
    let listInput = document.createElement("input");
    listDiv.classList.add("mb-3");
    listInput.classList.add("form-control");
    listInput.setAttribute("type", "text");
    listInput.placeholder = "https://...";
    listDiv.appendChild(listInput);
    listItem.appendChild(listDiv);
    document.getElementsByClassName("main_ul")[0].appendChild(listItem);
  }),
);

const bindRemoveLink = oncePerElement((button: HTMLElement) =>
  button.addEventListener("click", function () {
    let listItem = document.getElementsByClassName("main_ul")[0].lastChild;
    document.getElementsByClassName("main_ul")[0].removeChild(listItem!);
  }),
);

// The link fields are sent as part of the past experiences text. They are moved
// into it only when the form is sent, so a refused send keeps them on the page.
function saveLinks() {
  let past_exp = document.getElementById(
    "project_proposal_past_experiences",
  ) as HTMLInputElement;
  let past_exp_add = past_exp.value + "|";
  while (document.getElementsByClassName("main_ul")[0].firstChild) {
    past_exp_add +=
      (
        document.getElementsByClassName("main_ul")[0].firstChild!.lastChild!
          .lastChild as HTMLInputElement
      ).value + ",";
    document
      .getElementsByClassName("main_ul")[0]
      .removeChild(document.getElementsByClassName("main_ul")[0].firstChild!);
  }
  past_exp.value = past_exp_add;
}

const bindSubmitChecks = oncePerElement((form: HTMLFormElement) =>
  form.addEventListener("submit", (e) => {
    let clientBackground = document.querySelector<TrixEditorElement>(
      "trix-editor[input='project_proposal_client_background']",
    )!;
    let clientBackgroundValue = clientBackground.value;
    if (clientBackgroundValue.length < 1) {
      e.preventDefault();
      e.stopPropagation();
      clientBackground.focus();
      clientBackground.style.border = "1px solid #dc3545";
      if (!clientBackground.parentElement!.querySelector(".invalid-feedback")) {
        let clientFeedback = document.createElement("div");
        clientFeedback.classList.add("invalid-feedback");

        clientFeedback.innerText = form.dataset.clientBackgroundMissing!;
        clientBackground.parentElement!.appendChild(clientFeedback);
        clientBackground.classList.add("is-invalid");
      }
    }
    let projectDescription = document.querySelector<TrixEditorElement>(
      "trix-editor[input='project_proposal_description']",
    )!;
    let projectDescriptionValue = projectDescription.value;
    if (projectDescriptionValue.length < 1) {
      e.preventDefault();
      e.stopPropagation();
      projectDescription.focus();
      projectDescription.style.border = "1px solid #dc3545";
      if (
        !projectDescription.parentElement!.querySelector(".invalid-feedback")
      ) {
        let projectDescriptionFeedback = document.createElement("div");
        projectDescriptionFeedback.classList.add("invalid-feedback");
        projectDescriptionFeedback.innerText = form.dataset.descriptionMissing!;
        projectDescription.classList.add("is-invalid");
        projectDescription.parentElement!.appendChild(
          projectDescriptionFeedback,
        );
      }
    }
    if (!e.defaultPrevented) saveLinks();
  }),
);

// The links saved with the proposal, shown as link fields. A page Turbo
// restores from its cache already shows them, so they are added only to an
// empty list.
const showSavedLinks = oncePerElement((savedLinks: HTMLInputElement) => {
  const list = document.getElementsByClassName("main_ul")[0];
  if (list.children.length > 0) return;
  // The text ends at the first bar. Every part after it is kept as links.
  const [, ...links] = savedLinks.value.split("|");
  for (const url of links.join(",").split(",")) {
    if (url == "") continue;
    let listItem = document.createElement("li");
    let listDiv = document.createElement("div");
    let listInput = document.createElement("input");
    listDiv.classList.add("mb-3");
    listInput.classList.add("form-control");
    listInput.setAttribute("type", "text");
    listInput.placeholder = savedLinks.dataset.linkPlaceholder!;
    listInput.value = url;
    listDiv.appendChild(listInput);
    listItem.appendChild(listDiv);
    list.appendChild(listItem);
  }
});

onEveryPageLoad(() => {
  bindAddLink(document.getElementById("link-list"));
  bindRemoveLink(document.getElementById("remove-link-list"));
  bindSubmitChecks(
    document.getElementById("project_proposal_form") as HTMLFormElement | null,
  );
  bindInputRows(document.getElementById("new-file-input"));
  bindInputRows(document.getElementById("new-photo-input"));
  showSavedLinks(
    document.getElementById(
      "ignore_past_experiences",
    ) as HTMLInputElement | null,
  );
});
