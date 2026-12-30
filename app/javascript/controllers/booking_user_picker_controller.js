import { Controller } from "@hotwired/stimulus";

import { remoteUserSearch } from "../src/remote_user_search.js";
import { reportFailure, requestJson } from "../src/request_error.js";
import { newTomSelect } from "../src/tom_select.js";

// The admin user picker. The server does the matching (name or username, at least `minLength`
// characters), and the list always obeys one rule: it holds only the server's answer for exactly the text
// now in the box, and nothing when that text is shorter than the minimum.
//  - an answer is accepted only if its query is still the text in the box; a failed one is said in a toast;
//  - whenever the text differs from the answered query (typing, or Tom Select itself emptying the box on
//    selection, close or clear) the options are dropped before anything is shown.
// `score` always 1 keeps Tom Select from filtering the server's matches again by name.
function userPicker(select) {
  const minLength = Number(select.dataset.minLength);
  const hint = select.dataset.hint;
  let answeredQuery = null;

  const search = remoteUserSearch({
    minLength,
    current: (picker) => picker.inputValue(),
    request: (query) =>
      requestJson(
        `/sub_space_booking/users?query=${encodeURIComponent(query)}`,
        undefined,
        { requireBody: true },
      ),
    onError: reportFailure,
    offer(people, query) {
      answeredQuery = query;
      return people;
    },
  });

  const picker = newTomSelect(select, {
    plugins: ["remove_button"],
    valueField: "id",
    labelField: "name",
    searchField: ["name"],
    options: [],
    score: () => () => 1,
    render: {
      not_loading: () => {
        const el = document.createElement("div");
        el.className = "no-results";
        el.textContent = hint;
        return el;
      },
    },
    ...search,
  });

  const dropStaleOptions = () => {
    if (answeredQuery === null || answeredQuery === picker.inputValue()) return;
    answeredQuery = null;
    picker.clearOptions();
    picker.refreshOptions(false);
  };
  picker.hook("before", "refreshOptions", dropStaleOptions);
  picker.hook("after", "onInput", dropStaleOptions);
  picker.hook("after", "setTextboxValue", dropStaleOptions);
  return picker;
}

// The admin panel's "Permit Access" user search on its select.
export default class extends Controller {
  connect() {
    this.picker = userPicker(this.element);
  }

  // Also leaves the plain select in the copy Turbo caches of the page. There is no
  // picker to remove when connect() could not build one.
  disconnect() {
    this.picker?.destroy();
  }
}
