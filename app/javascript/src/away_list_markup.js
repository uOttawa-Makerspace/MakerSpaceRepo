// The elements of one away piece: its button and the list it opens, run by the
// away-list controller. Titles and descriptions are free text, so everything
// goes in as text, and a colour from the settings goes through the browser's
// own style parser.
import { element } from "./element.js";

// One entry of a person: the name at the left, its times at the right, and the
// reason below. A person with several entries is named once; the rest keep the
// name for screen readers only.
function entryElement({ id, time, reason, editable }, { name, color }, again) {
  const swatch = element("span", {
    class: again ? "away-swatch away-again" : "away-swatch",
    "aria-hidden": "true",
  });
  swatch.style.backgroundColor = color;
  const words = [
    swatch,
    element("span", { class: again ? "visually-hidden" : "away-name" }, name),
    element("span", { class: "away-time" }, time),
  ];
  if (reason) words.push(element("span", { class: "away-reason" }, reason));
  const opens = editable
    ? element("button", {
        type: "button",
        class: "away-row",
        "data-action": "away-list#pick",
        "data-away-list-id-param": id,
      })
    : element("span", { class: "away-row" });
  opens.append(...words);
  return opens;
}

const personElement = (person) =>
  element(
    "li",
    {},
    ...person.entries.map((each, i) => entryElement(each, person, i > 0)),
  );

// Numbers the last lines, so that each list can name its own as what describes
// it: a screen reader reads it as the list is entered.
let lastLines = 0;

export function awayElement({ text, name, heading, people, notCounted }) {
  const button = element(
    "button",
    {
      type: "button",
      class: "away-button",
      "aria-label": name,
      "aria-haspopup": "dialog",
      "aria-expanded": "false",
      "data-away-list-target": "button",
      "data-action": "pointerdown->away-list#pressStarted away-list#press",
    },
    text,
  );
  const names = element("ul", {});
  // Over the whole page (popover), so no column or scroller cuts it, and it
  // closes on Escape or a press elsewhere. A press in it must not reach the
  // calendar, which would start choosing a time under it.
  const list = element(
    "div",
    {
      class: "away-list",
      popover: "auto",
      role: "dialog",
      tabindex: "-1",
      "aria-label": heading,
      "data-away-list-target": "list",
      "data-action":
        "beforetoggle->away-list#toggled focusin->away-list#keep mousedown->away-list#contain:stop touchstart->away-list#contain:stop:passive click->away-list#contain:stop",
    },
    element("p", { class: "away-heading" }, heading),
    names,
  );
  if (notCounted) {
    const id = `away-not-counted-${++lastLines}`;
    list.setAttribute("aria-describedby", id);
    list.append(element("p", { class: "away-not-counted", id }, notCounted));
  }
  // Its rows are made as it opens for the first time: a crowded week has
  // hundreds of pieces, and the calendar draws them all again at every change.
  list.addEventListener(
    "beforetoggle",
    () => names.append(...people().map(personElement)),
    { once: true },
  );
  return element(
    "div",
    {
      class: "away",
      "data-controller": "away-list",
      "data-action":
        "pointerenter->away-list#enter pointermove->away-list#point pointerleave->away-list#leave focusout->away-list#blurred scroll@document->away-list#scrolled:capture resize@window->away-list#place",
    },
    button,
    list,
  );
}
