// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";
import Confirmation from "../../../app/javascript/controllers/confirmation_controller.js";

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
  vi.unstubAllGlobals();
});

async function mount() {
  document.body.innerHTML = `<button id="b" disabled data-controller="confirmation"
    data-action="click->confirmation#ask" data-confirmation-message-value="Sure?"></button>`;
  application = Application.start();
  application.register("confirmation", Confirmation);
  await settle();
  const button = document.getElementById("b");
  const confirmed = vi.fn();
  const clicked = vi.fn();
  button.addEventListener("confirmation:confirmed", confirmed);
  button.addEventListener("click", clicked);
  return { button, confirmed, clicked };
}

describe("confirmation", () => {
  it("enables the element and announces an accepted prompt", async () => {
    vi.stubGlobal(
      "confirm",
      vi.fn(() => true),
    );
    window.confirm = confirm;
    const { button, confirmed } = await mount();
    expect(button.disabled).toBe(false);
    button.click();
    expect(confirm).toHaveBeenCalledWith("Sure?");
    expect(confirmed).toHaveBeenCalledTimes(1);
  });

  it("announces nothing and stops the click when declined", async () => {
    vi.stubGlobal(
      "confirm",
      vi.fn(() => false),
    );
    window.confirm = confirm;
    const { button, confirmed, clicked } = await mount();
    button.click();
    expect(confirmed).not.toHaveBeenCalled();
    expect(clicked).not.toHaveBeenCalled();
  });
});

// A file input that sends its file straight to storage: Active Storage holds back
// the submit, uploads, and then clicks the button again from its own code.
describe("confirmation on a form with a direct upload", () => {
  let answers;

  async function mountForm({ chosen = 1, direct = true } = {}) {
    answers = vi.fn(() => true);
    vi.stubGlobal("confirm", answers);
    window.confirm = confirm;
    document.body.innerHTML = `<form>
      <input type="file" ${direct ? 'data-direct-upload-url="/uploads"' : ""}>
      <input type="submit" disabled data-controller="confirmation"
        data-action="click->confirmation#ask" data-confirmation-message-value="Send?">
    </form>`;
    const files = Array.from(
      { length: chosen },
      () => new File(["x"], "a.pdf"),
    );
    Object.defineProperty(document.querySelector("[type=file]"), "files", {
      value: files,
    });
    application = Application.start();
    application.register("confirmation", Confirmation);
    await settle();
    document
      .querySelector("form")
      .addEventListener("submit", (event) => event.preventDefault());
    return document.querySelector("[type=submit]");
  }

  // The browser marks a person's click as trusted and a script's click as not.
  function click(button, { byPerson }) {
    const event = new MouseEvent("click", { bubbles: true, cancelable: true });
    Object.defineProperty(event, "isTrusted", { value: byPerson });
    button.dispatchEvent(event);
    return event;
  }

  it("does not ask again for the click the upload makes", async () => {
    const button = await mountForm();
    const confirmed = vi.fn();
    button.addEventListener("confirmation:confirmed", confirmed);
    click(button, { byPerson: true });
    const upload = click(button, { byPerson: false });
    expect(answers).toHaveBeenCalledTimes(1);
    expect(confirmed).toHaveBeenCalledTimes(1);
    expect(upload.defaultPrevented).toBe(false);
  });

  it("covers only one click made by a script", async () => {
    const button = await mountForm();
    click(button, { byPerson: true });
    click(button, { byPerson: false });
    click(button, { byPerson: false });
    expect(answers).toHaveBeenCalledTimes(2);
  });

  it("asks again when the person clicks again, as after a failed upload", async () => {
    const button = await mountForm();
    click(button, { byPerson: true });
    answers.mockReturnValue(false);
    const retry = click(button, { byPerson: true });
    expect(answers).toHaveBeenCalledTimes(2);
    expect(retry.defaultPrevented).toBe(true);
    // the declined question leaves nothing accepted for a later upload
    click(button, { byPerson: false });
    expect(answers).toHaveBeenCalledTimes(3);
  });

  it("asks for a script's click when no file waits for upload", async () => {
    const button = await mountForm({ chosen: 0 });
    click(button, { byPerson: true });
    click(button, { byPerson: false });
    expect(answers).toHaveBeenCalledTimes(2);
  });

  it("asks for a script's click when the file input does not upload directly", async () => {
    const button = await mountForm({ direct: false });
    click(button, { byPerson: true });
    click(button, { byPerson: false });
    expect(answers).toHaveBeenCalledTimes(2);
  });
});
