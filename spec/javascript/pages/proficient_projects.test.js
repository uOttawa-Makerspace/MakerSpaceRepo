// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("datatables.net-bs5", () => ({
  default: class {
    static ext = {};
  },
}));

const $ = (id) => document.getElementById(id);

// Each example imports the page script afresh over its page, without a
// turbo:load, as Turbo does when it adds the script on a visit after that
// visit's turbo:load. The listeners of the import are removed afterwards.
const documentListeners = [];
async function importOver(html) {
  document.body.innerHTML = html;
  vi.resetModules();
  const listen = vi.spyOn(document, "addEventListener");
  await import("../../../app/javascript/entrypoints/proficient_projects.js");
  documentListeners.push(...listen.mock.calls.map(([type, fn]) => [type, fn]));
  listen.mockRestore();
}
const turboLoad = () => document.dispatchEvent(new Event("turbo:load"));

afterEach(() => {
  for (const [type, fn] of documentListeners.splice(0)) {
    document.removeEventListener(type, fn);
  }
});

const form = `
  <button class="pp-status-button">Awarded</button>
  <div id="photos">
    <div class="input-group">
      <input type="file" id="images_">
      <button id="new-photo-input" data-remove-label="Remove"><i></i></button>
    </div>
  </div>
  <table><tr><td><span id="7" class="file-remove">remove</span></td></tr></table>
  <input type="hidden" id="deletefiles" value="">
  <div><img class="image-item"><span id="9" class="image-remove"></span></div>
  <input type="hidden" id="deleteimages" value="">
  <div id="link-container">
    <div class="tr-row"><select></select><button class="tr-delete-button"><i></i></button></div>
  </div>
  <button id="new-tr">New Requirement</button>
  <div id="new-link-input" style="visibility: hidden;"><input value="x"><button class="tr-delete-button"><i></i></button></div>`;

describe("proficient project page script reached by a Turbo visit", () => {
  it("sets up the page it came with before any turbo:load", async () => {
    await importOver(form);
    expect(document.querySelector(".pp-status-button").className).toContain(
      "btn-success",
    );
    $("new-photo-input").click();
    expect($("photos").children).toHaveLength(2);
    $("new-tr").click();
    expect($("link-container").children).toHaveLength(2);
  });

  it("binds each control once over a later load of the same page", async () => {
    await importOver(form);
    turboLoad();

    $("new-photo-input").click();
    expect($("photos").children).toHaveLength(2);
    $("new-tr").click();
    expect($("link-container").children).toHaveLength(2);
    $("7").click();
    expect($("deletefiles").value).toBe("7,");
    $("9").click();
    expect($("deleteimages").value).toBe("9,");
  });

  it("removes an added row and a requirement row with their buttons", async () => {
    await importOver(form);
    turboLoad();
    $("new-photo-input").click();
    $("photos").children[1].querySelector("button").click();
    expect($("photos").children).toHaveLength(1);
    document.querySelector(".tr-row .tr-delete-button").click();
    expect(document.querySelector(".tr-row")).toBeNull();
  });

  it("removes the rows a page restored from the cache came with", async () => {
    const restored = form
      .replace(
        "</div>\n  </div>\n  <table>",
        '</div>\n    <div class="input-group"><input type="file"><button class="btn-danger"><i></i></button></div>\n  </div>\n  <table>',
      )
      .replace(
        '<div id="link-container">',
        '<div id="link-container"><div class="added"><select></select><button class="tr-delete-button"><i></i></button></div>',
      );
    await importOver(restored);
    turboLoad();
    $("photos").querySelector(".btn-danger i").click();
    expect($("photos").children).toHaveLength(1);
    document.querySelector(".added .tr-delete-button i").click();
    expect(document.querySelector(".added")).toBeNull();
    expect(document.querySelector(".tr-row")).not.toBeNull();
  });

  it("sets up the form of a later page", async () => {
    await importOver("<p>another page</p>");
    document.body.innerHTML = form;
    turboLoad();
    $("new-photo-input").click();
    expect($("photos").children).toHaveLength(2);
  });
});

describe("proficient project statuses and form checks", () => {
  it("colours each status button by its status", async () => {
    await importOver(`
      <button class="pp-status-button">Revoked</button>
      <button class="pp-status-button">Awarded</button>
      <button class="pp-status-button">Pending</button>`);
    const classes = [...document.querySelectorAll(".pp-status-button")].map(
      (b) => b.className,
    );
    expect(classes).toEqual([
      "pp-status-button btn-danger",
      "pp-status-button btn-success",
      "pp-status-button btn-warning",
    ]);
  });

  const newForm = (extra = "") => `
    <form id="new_proficient_project">
      <input type="file" id="files_">
      <div><input type="file" id="images_"></div>
      ${extra}
    </form>`;
  const submit = () => {
    const event = new Event("submit", { cancelable: true });
    document.querySelector("form").dispatchEvent(event);
    return event;
  };

  it("keeps a new project without an image from being sent, once with one message", async () => {
    await importOver(newForm());
    expect(submit().defaultPrevented).toBe(true);
    expect($("images_").classList.contains("is-invalid")).toBe(true);
    expect(document.activeElement).toBe($("files_"));
    const feedback = () =>
      $("images_").parentElement.querySelectorAll(".invalid-feedback");
    expect(feedback()).toHaveLength(1);
    expect(feedback()[0].textContent).toBe("Please upload at least one image");
    expect(feedback()[0].classList.contains("text-center")).toBe(true);

    expect(submit().defaultPrevented).toBe(true);
    expect(feedback()).toHaveLength(1);
  });

  it("sends a project with an image chosen now", async () => {
    await importOver(newForm());
    Object.defineProperty($("images_"), "files", { value: [{}] });
    expect(submit().defaultPrevented).toBe(false);
    expect($("images_").classList.contains("is-invalid")).toBe(false);
  });

  it("sends an edited project that already has an uploaded image", async () => {
    await importOver(
      newForm('<div><img class="image-item"></div>').replace(
        'id="new_proficient_project"',
        'class="edit_proficient_project"',
      ),
    );
    expect(submit().defaultPrevented).toBe(false);
  });

  it("checks the edit form too", async () => {
    await importOver(
      newForm().replace(
        'id="new_proficient_project"',
        'class="edit_proficient_project"',
      ),
    );
    expect(submit().defaultPrevented).toBe(true);
  });

  it("ignores clicks in the requirement rows that are not on a delete button", async () => {
    await importOver(form);
    document.querySelector(".tr-row select").click();
    expect(document.querySelector(".tr-row")).not.toBeNull();
  });
});
