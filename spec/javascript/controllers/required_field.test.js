// @vitest-environment happy-dom
import { afterEach, describe, expect, it } from "vitest";
import { Application } from "@hotwired/stimulus";
import RequiredField from "../../../app/javascript/controllers/required_field_controller.js";

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
});

async function mount() {
  document.body.innerHTML = `
    <div data-controller="required-field">
      <input id="field" required
             data-action="invalid->required-field#show input->required-field#refresh">
      <div id="message" hidden data-required-field-target="message">Add one</div>
    </div>`;
  application = Application.start();
  application.register("required-field", RequiredField);
  await settle();
  return {
    field: document.getElementById("field"),
    message: document.getElementById("message"),
  };
}

describe("required-field", () => {
  it("shows its message when the browser finds the field empty", async () => {
    const { field, message } = await mount();
    field.dispatchEvent(new Event("invalid"));
    expect(message.hidden).toBe(false);
  });

  it("keeps the message while the field is still empty", async () => {
    const { field, message } = await mount();
    field.dispatchEvent(new Event("invalid"));
    field.dispatchEvent(new Event("input"));
    expect(message.hidden).toBe(false);
  });

  it("hides the message once the field is filled", async () => {
    const { field, message } = await mount();
    field.dispatchEvent(new Event("invalid"));
    field.value = "A lamp";
    field.dispatchEvent(new Event("input"));
    expect(message.hidden).toBe(true);
  });
});
