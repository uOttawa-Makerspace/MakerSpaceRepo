import TomSelect from "tom-select";
import { tomSelectOptions } from "./page_locale.js";
import type { PickerSettings } from "./page_locale.js";

// The element a TomSelect is built on (a select or an input, which the callers
// hold as any Element).
type PickerElement = TomSelect["input"];

// A select with the TomSelect built on it.
export type PickerSelect = HTMLSelectElement & PickerElement;

// TomSelect sets the select's tabindex to -1 and uses the select's own tabindex
// for its control. The tabindex the view gave the select (often none) is kept
// on the select, so a cached copy can give it back.
function rememberTabIndex(el: PickerElement) {
  el.dataset.viewTabindex = el.getAttribute("tabindex") ?? "";
}

function restoreTabIndex(el: PickerElement) {
  const viewTabindex = el.dataset.viewTabindex;
  if (viewTabindex) el.setAttribute("tabindex", viewTabindex);
  else el.removeAttribute("tabindex");
}

// A page Turbo restores from its cache is a copy of the page as it was left: a
// select on it still carries the markup of its TomSelect, but no TomSelect.
// That markup is removed first, so the new TomSelect replaces it rather than
// adding a second one beside it, and can be reached with Tab like the first.
function clearCachedTomSelect(el: PickerElement) {
  if (!el.classList.contains("tomselected")) return;
  const wrapper = el.nextElementSibling;
  if (wrapper && wrapper.classList.contains("ts-wrapper")) wrapper.remove();
  el.classList.remove("tomselected", "ts-hidden-accessible");
  restoreTabIndex(el);
}

// TomSelect filters its list for the typed text 300 ms after the typing by
// default, and that late filtering opens the list and takes the focus back,
// even after an option was picked and another field chosen meanwhile. The list
// is filtered as the text is typed instead (a server search keeps its own
// delay, loadThrottle).
const FILTER_AS_TYPED = { refreshThrottle: 0 };

// A TomSelect for the select, with its texts in the page's language, in place
// of any copy of an earlier one a cache restore left beside it.
export function newTomSelect(el: Element, options?: PickerSettings) {
  clearCachedTomSelect(el as PickerElement);
  rememberTabIndex(el as PickerElement);
  return new TomSelect(
    el as PickerElement,
    tomSelectOptions(el as PickerElement, { ...FILTER_AS_TYPED, ...options }),
  );
}

// The select's TomSelect: the one an earlier load of the same page gave it, or
// a new one. Turbo runs a page's scripts again on every visit and restore.
export function tomSelectFor(el: Element, options?: PickerSettings) {
  return (el as PickerElement).tomselect ?? newTomSelect(el, options);
}

// Picks the values on the select, adding an option for a value the picker
// found (a server search) that the select did not list.
function pickValues(el: Element, picks: [string, string][]) {
  picks.forEach(([value, label]) => {
    let option = [...el.querySelectorAll("option")].find(
      (o) => o.value === value,
    );
    if (!option) {
      option = el.ownerDocument.createElement("option");
      option.value = value;
      option.textContent = label;
      el.append(option);
    }
    option.selected = true;
  });
}

// The picked values of the picker, each with its label.
function pickedValues(picker: TomSelect): [string, string][] {
  const labelField = picker.settings.labelField;
  return [picker.getValue()]
    .flat()
    .filter((value) => value !== "")
    .map((value) => [value, picker.options[value]?.[labelField] ?? value]);
}

// Removes the select's TomSelect, with its document listeners, and leaves the
// select holding the values picked in it. TomSelect puts back the options the
// select had when the picker was built, so a page Turbo copies into its cache
// as it leaves would otherwise lose what was picked.
export function removeTomSelect(el: Element) {
  const picker = (el as PickerElement).tomselect;
  if (!picker) return;
  const picks = pickedValues(picker);
  picker.destroy();
  el.querySelectorAll("option").forEach((o) => (o.selected = false));
  pickValues(el, picks);
}
