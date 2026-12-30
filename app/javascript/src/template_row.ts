// Adds a copy of the page's hidden template row (#new-link-input) at the end of
// its list (#link-container), shown, with each input as the page drew it, and
// returns the copy.
export function addTemplateRow() {
  const row = document
    .getElementById("new-link-input")!
    .cloneNode(true) as HTMLElement;
  document.getElementById("link-container")!.append(row);
  row.removeAttribute("id");
  row.querySelectorAll("input").forEach((input) => {
    input.value = input.defaultValue;
  });
  row.style.visibility = "visible";
  return row;
}
