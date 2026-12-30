import { latestOnly } from "../src/latest_only.js";
import { reportFailure, requestText } from "../src/request_error.js";

// A search is sent for every key: a slow answer may not replace a newer one.
const latest = latestOnly();

// Draws the badges matching the text, all of them for an empty one. A refused
// search leaves the list as it was.
function showBadges(query: string) {
  const path = query
    ? `/badges?search=${encodeURIComponent(query)}`
    : "/badges";
  // the index.js.erb fragment is only served to same-origin XHR
  latest(
    requestText(path, {
      headers: { Accept: "*/*", "X-Requested-With": "XMLHttpRequest" },
    }),
  )
    .then((html) => {
      document.getElementsByClassName("badge_list")[0].innerHTML = html;
    })
    .catch(reportFailure);
}

document
  .getElementById("search_bar")
  ?.addEventListener("keyup", function (event) {
    event.preventDefault();
    const query = (this as HTMLInputElement).value;
    if (query === "" || query.length > 2 || query === ".") showBadges(query);
  });

document
  .querySelector("#add-to-linkedin")
  ?.addEventListener("click", downloadSVGAsPNG);

function downloadSVGAsPNG() {
  const canvas = document.createElement("canvas");
  const svg = document.querySelector("svg");
  const base64doc = btoa(unescape(encodeURIComponent(svg!.outerHTML)));
  const w = 250;
  const h = 250;
  const img_to_download = document.createElement("img");
  img_to_download.src = "data:image/svg+xml;base64," + base64doc;
  img_to_download.onload = function () {
    canvas.setAttribute("width", w as unknown as string);
    canvas.setAttribute("height", h as unknown as string);
    canvas.getContext("2d")!.drawImage(img_to_download, 0, 0, w, h);
    const a = document.createElement("a");
    a.download = "download.png";
    a.href = canvas.toDataURL("image/png");
    a.dispatchEvent(new MouseEvent("click"));
  };
}
