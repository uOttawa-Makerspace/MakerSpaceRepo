// A row matches when the markup of one of its cells contains the filter.
function rowMatches(row: Element, filter: string) {
  return [...row.getElementsByTagName("td")].some((cell) =>
    cell.innerHTML.toUpperCase().includes(filter),
  );
}

// Hides the rows below the first whose cells do not contain the text typed in
// the input, ignoring case.
window.findSession = function (table_class, id = "query") {
  const input = document.getElementById(id) as HTMLInputElement;
  const filter = input.value.toUpperCase();
  const table = document.getElementsByClassName(table_class)[0];
  const rows = [...table.getElementsByTagName("tr")].slice(1);
  rows.forEach((row) => {
    row.style.display = rowMatches(row, filter) ? "" : "none";
  });
};

// Every table on the page shares one direction: the first call ticks.
let selectNext = true;
window.selectAll = function (table_id) {
  const boxes = document
    .getElementById(table_id)!
    .getElementsByTagName("input");
  for (const box of boxes) box.checked = selectNext;
  selectNext = !selectNext;
  return false;
};
