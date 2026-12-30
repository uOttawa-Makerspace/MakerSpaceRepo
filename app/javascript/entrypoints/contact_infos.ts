import { oncePerElement, onEveryPageLoad } from "../src/on_page.js";

// The index of the next added block. The server's blocks count up from 0, so a
// time stamp never meets one of theirs.
let nextIndex = Date.now();

// The add button of the opening hours: each click adds an empty opening hour
// form, made from the page's template.
const bindAddOpeningHour = oncePerElement((addNewOpeningHourButton: Element) =>
  addNewOpeningHourButton.addEventListener("click", () => {
    const block = document.createElement("div");
    // Replace the array index
    block.innerHTML = document
      .querySelector("#newOpeningHourSubForm")!
      .innerHTML.replaceAll("CHILDINDEX", String(nextIndex++));
    document.querySelector("#openingHours")!.appendChild(block);
  }),
);

onEveryPageLoad(() => {
  bindAddOpeningHour(
    document.querySelector<HTMLButtonElement>("#addNewOpeningHour"),
  );
});
