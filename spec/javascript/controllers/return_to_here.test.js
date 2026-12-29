// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { Application } from "@hotwired/stimulus";

const { default: ReturnToHere } =
  await import("../../../app/javascript/controllers/return_to_here_controller.js");

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

// The switch as the header draws it, with the page to return to as the server
// wrote it.
async function pressedAt(written, address) {
  window.happyDOM.setURL(`http://localhost${address}`);
  document.body.innerHTML = `
<form action="/locale" method="post" data-controller="return-to-here" data-action="return-to-here#keep">
  <input type="hidden" name="return_to" value="${written}">
  <button>Français</button>
</form>`;
  await settle();
  const form = document.querySelector("form");
  form.addEventListener("submit", (event) => event.preventDefault());
  form.requestSubmit();
  return form.elements.namedItem("return_to").value;
}

beforeEach(() => {
  application = Application.start();
  application.register("return-to-here", ReturnToHere);
});

afterEach(() => {
  application.stop();
  document.body.innerHTML = "";
});

describe("the language switch", () => {
  it("returns to the query the address has now", async () => {
    expect(
      await pressedAt(
        "/admin/calendar",
        "/admin/calendar?date=2025-03-23&hidden_events=meeting",
      ),
    ).toBe("/admin/calendar?date=2025-03-23&hidden_events=meeting");
  });

  it("drops what the address no longer has", async () => {
    expect(
      await pressedAt("/admin/calendar?date=2025-03-18", "/admin/calendar"),
    ).toBe("/admin/calendar");
  });

  it("leaves a language in the address out", async () => {
    expect(await pressedAt("/memberships", "/memberships?locale=en&x=1")).toBe(
      "/memberships?x=1",
    );
  });

  it("keeps the server's page where the address is a form's post address", async () => {
    expect(
      await pressedAt("/repositories/new?from=1", "/repositories?draft=2"),
    ).toBe("/repositories/new?from=1");
  });
});
