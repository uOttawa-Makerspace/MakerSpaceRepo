import { bindInputRows } from "../src/input_rows.js";
import { onEveryPageLoad } from "../src/on_page.js";

// The new make form: the gallery's add button and the rows it adds.
onEveryPageLoad(() =>
  bindInputRows(document.getElementById("new-photo-input")),
);
