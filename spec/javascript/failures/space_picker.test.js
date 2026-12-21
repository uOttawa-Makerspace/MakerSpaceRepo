// @vitest-environment happy-dom
// What the space picker tells the user when changing the space fails.
import { beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";
import { answerWith, dropConnection, reset, toasts } from "./support.js";

vi.mock("../../../app/javascript/src/csrf", () => ({ csrfHeaders: (h) => h }));
vi.mock("../../../app/javascript/src/toast", () => ({
  showToast: (message, options) => toasts.push({ message, ...options }),
}));

const { default: SpacePicker } =
  await import("../../../app/javascript/controllers/space_picker_controller.js");

const settle = () => new Promise((resolve) => setTimeout(resolve, 20));

async function choose() {
  document.body.innerHTML =
    '<select id="set_space_id" data-controller="space-picker" data-action="change->space-picker#change"><option value="3" selected>A</option></select>';
  const application = Application.start();
  application.register("space-picker", SpacePicker);
  await settle();
  document
    .getElementById("set_space_id")
    .dispatchEvent(new Event("change", { bubbles: true }));
  await settle();
  application.stop();
}

beforeEach(() => reset());

describe("space picker", () => {
  it("shows the server's reason when the change is refused", async () => {
    global.fetch = answerWith(422, { error: "Space is closed" });
    await choose();
    expect(toasts).toEqual([{ message: "Space is closed", type: "error" }]);
  });

  it("shows the generic text with the request reference when the answer has no reason", async () => {
    global.fetch = answerWith(500, "{}", {
      "X-Request-Id": "0123456789abcdef",
    });
    await choose();
    expect(toasts).toEqual([
      { message: "Reload and retry [01234567]", type: "error" },
    ]);
  });

  it("shows the translated network text when the connection drops", async () => {
    global.fetch = dropConnection();
    await choose();
    expect(toasts).toEqual([{ message: "Unreachable", type: "error" }]);
  });
});
