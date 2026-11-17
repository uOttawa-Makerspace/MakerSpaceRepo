// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

const shown = [];
vi.mock("bootstrap", () => ({
  Tab: { getOrCreateInstance: (el) => ({ show: () => shown.push(el.id) }) },
}));

const { default: CertificationJump } =
  await import("../../../app/javascript/controllers/certification_jump_controller.js");

const $ = (id) => document.getElementById(id);
let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

async function mount(html) {
  document.body.innerHTML = html;
  application = Application.start();
  application.register("certification-jump", CertificationJump);
  await settle();
  vi.useFakeTimers();
}

const select = `<select id="jump" data-action="change->certification-jump#jump">
  <option value=""></option><option value="training-card-1">Laser</option><option value="training-card-9">Gone</option>
</select>`;
const page = (
  tab = '<button id="skills-tab" data-certification-jump-target="tab"></button>',
) =>
  `<div data-controller="certification-jump">${tab}${select}
    <div id="training-card-1"><div class="card" id="card-1"></div></div>
  </div><div id="training-card-9"></div>`;

function pick(value) {
  $("jump").value = value;
  $("jump").dispatchEvent(new Event("change", { bubbles: true }));
}

beforeEach(() => {
  shown.length = 0;
  Element.prototype.scrollIntoView = vi.fn();
});

afterEach(() => {
  vi.useRealTimers();
  application?.stop();
  document.body.innerHTML = "";
});

// The certification quick jump of the volunteer stats page.
describe("certification jump", () => {
  it("shows the skills tab, scrolls to the card and highlights it for two seconds", async () => {
    await mount(page());
    pick("training-card-1");
    expect(shown).toEqual(["skills-tab"]);
    expect($("training-card-1").scrollIntoView).toHaveBeenCalledWith({
      behavior: "smooth",
      block: "center",
    });
    expect($("card-1").classList.contains("border-primary")).toBe(true);
    vi.advanceTimersByTime(2000);
    expect($("card-1").className).toBe("card");
  });

  it("does nothing for the empty choice or a card outside it", async () => {
    await mount(page());
    pick("");
    pick("training-card-9");
    expect(shown).toEqual([]);
    expect(Element.prototype.scrollIntoView).not.toHaveBeenCalled();
  });

  it("highlights the card itself when it has no inner card, without a tab", async () => {
    await mount(page("") + "");
    $("training-card-1").innerHTML = "";
    pick("training-card-1");
    expect(shown).toEqual([]);
    expect($("training-card-1").classList.contains("shadow")).toBe(true);
  });
});
