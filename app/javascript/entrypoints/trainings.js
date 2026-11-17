import { onEveryPageLoad } from "../src/on_page.js";
import { pageTable } from "../src/page_table.js";

onEveryPageLoad(() => {
  pageTable(document.getElementById("trainings-table"));
});
