// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";

import { Modal } from "bootstrap";

const { closeSaved, sendOnce } =
  await import("../../../app/javascript/src/calendar_dialog.js");
const { rangeSource } =
  await import("../../../app/javascript/src/range_source.js");

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  document.body.replaceChildren();
});

// A Bootstrap dialog that fades in and out; under fake timers its transitions
// end only when the test runs the timers.
function fadingDialog() {
  const dialog = document.createElement("div");
  dialog.className = "modal fade";
  dialog.innerHTML = '<div class="modal-dialog"></div>';
  document.body.append(dialog);
  return dialog;
}

function openDialog(dialog) {
  Modal.getOrCreateInstance(dialog, { backdrop: false }).show();
  vi.runAllTimers();
}

describe("closeSaved", () => {
  it("closes an open dialog, marked saved while it hides and not afterwards", () => {
    vi.useFakeTimers();
    const dialog = fadingDialog();
    openDialog(dialog);
    let markedWhileHiding;
    dialog.addEventListener(
      "hide.bs.modal",
      () => (markedWhileHiding = dialog.dataset.saved),
    );

    closeSaved(dialog);
    vi.runAllTimers();

    expect(markedWhileHiding).toBe("true");
    expect(dialog.dataset.saved).toBeUndefined();
    expect(dialog.classList.contains("show")).toBe(false);
  });

  it("closes a dialog saved while it is still opening, once it has opened", () => {
    vi.useFakeTimers();
    const dialog = fadingDialog();
    Modal.getOrCreateInstance(dialog, { backdrop: false }).show();
    expect(dialog.classList.contains("show")).toBe(true);

    closeSaved(dialog);
    vi.runAllTimers();

    expect(dialog.classList.contains("show")).toBe(false);
    expect(dialog.style.display).toBe("none");
  });

  it("leaves a dialog closed before the answer came closed when it opens again", () => {
    vi.useFakeTimers();
    const dialog = fadingDialog();
    openDialog(dialog);
    Modal.getInstance(dialog).hide();
    vi.runAllTimers();

    closeSaved(dialog);
    openDialog(dialog);

    expect(dialog.classList.contains("show")).toBe(true);
  });

  it("does nothing for a dialog that was never opened", () => {
    expect(() => closeSaved(document.createElement("div"))).not.toThrow();
  });
});

describe("sendOnce", () => {
  // A dialog with a form and the place a refusal is shown in.
  function watchedDialog() {
    const dialog = document.createElement("div");
    dialog.innerHTML =
      '<div id="calendar_dialog_alert"></div><form><button></button></form>';
    document.body.append(dialog);
    sendOnce(dialog);
    return dialog;
  }

  const fire = (dialog, name, detail) =>
    dialog
      .querySelector("form")
      .dispatchEvent(
        new CustomEvent(name, { detail, bubbles: true, cancelable: true }),
      );
  // Whether a press on the form would be sent.
  const sends = (dialog) => fire(dialog, "submit");
  const send = (dialog) => fire(dialog, "turbo:submit-start");
  const end = (dialog, success, contentType) =>
    fire(dialog, "turbo:submit-end", {
      success,
      fetchResponse: contentType && { contentType },
    });
  const stream = "text/vnd.turbo-stream.html; charset=utf-8";
  const observed = () => new Promise((done) => setTimeout(done));

  async function draw(dialog, html) {
    dialog.querySelector("#calendar_dialog_alert").innerHTML = html;
    await observed();
  }

  it("sends nothing more from the send until the answer is drawn", async () => {
    const dialog = watchedDialog();
    expect(sends(dialog)).toBe(true);
    send(dialog);
    expect(sends(dialog)).toBe(false);

    end(dialog, true, stream);
    await draw(dialog, "");

    expect(sends(dialog)).toBe(false);
  });

  it("sends again once a refusal is shown in the dialog", async () => {
    const dialog = watchedDialog();
    send(dialog);
    end(dialog, true, stream);

    await draw(dialog, '<div class="alert">Failed</div>');

    expect(sends(dialog)).toBe(true);
  });

  it.each([
    ["the network fails", false, undefined],
    ["the server answers with an error page", false, "text/html"],
    ["the answer is another page", true, "text/html"],
  ])("sends again when %s", (_case, success, contentType) => {
    const dialog = watchedDialog();
    send(dialog);

    end(dialog, success, contentType);

    expect(sends(dialog)).toBe(true);
  });

  it("sends again once the dialog is hidden, also when the answer comes after that", () => {
    const dialog = watchedDialog();
    send(dialog);

    dialog.dispatchEvent(new Event("hidden.bs.modal"));
    expect(sends(dialog)).toBe(true);
    end(dialog, true, stream);

    expect(sends(dialog)).toBe(true);
  });
});

describe("a range source that forgets", () => {
  it("asks the feed again for the same range after forget", async () => {
    const fetchMock = vi.fn(async () => ({ ok: true, json: async () => [1] }));
    vi.stubGlobal("fetch", fetchMock);
    const source = rangeSource(
      "x",
      "/feed",
      (rows) => rows,
      (rows) => rows,
    );
    const ask = () =>
      new Promise((resolve, reject) =>
        source.events({ startStr: "a", endStr: "b" }, resolve, reject),
      );

    await ask();
    await ask();
    expect(fetchMock).toHaveBeenCalledTimes(1);

    source.forget();
    await ask();
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });
});
