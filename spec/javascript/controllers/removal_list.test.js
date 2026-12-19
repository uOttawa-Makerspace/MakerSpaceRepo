// @vitest-environment happy-dom
import { afterEach, describe, expect, it } from "vitest";
import { Application } from "@hotwired/stimulus";
import RemovalList from "../../../app/javascript/controllers/removal_list_controller.js";

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const $ = (id) => document.getElementById(id);

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
});

const item = (id) => `
  <div id="item-${id}" data-removal-list-target="item">
    <img alt="">
    <div class="footer">
      <span id="remove-${id}" data-action="click->removal-list#remove"
            data-removal-list-id-param="${id}">remove</span>
    </div>
  </div>`;

async function mount(html) {
  document.body.innerHTML = html;
  application = Application.start();
  application.register("removal-list", RemovalList);
  await settle();
}

describe("removal-list", () => {
  it("adds each removed item's id to the hidden field and takes the whole item off", async () => {
    await mount(`<div id="list" data-controller="removal-list">${item(11)}${item(12)}
      <input id="ids" type="hidden" value="" data-removal-list-target="ids"></div>`);
    const event = new Event("click", { cancelable: true, bubbles: true });
    $("remove-11").dispatchEvent(event);
    $("remove-12").click();
    expect($("ids").value).toBe("11,12,");
    expect(event.defaultPrevented).toBe(true);
    expect($("list").querySelectorAll("img")).toHaveLength(0);
    expect($("list").contains($("ids"))).toBe(true);
  });

  it("leaves another list's items and hidden field alone", async () => {
    await mount(`
      <div data-controller="removal-list">${item(11)}
        <input id="ids" type="hidden" value="" data-removal-list-target="ids"></div>
      <div data-controller="removal-list">${item(21)}
        <input id="other-ids" type="hidden" value="" data-removal-list-target="ids"></div>`);
    $("remove-11").click();
    expect($("ids").value).toBe("11,");
    expect($("other-ids").value).toBe("");
    expect($("item-21")).not.toBeNull();
  });

  it("records the id once when a removed item's button is clicked again before it is gone", async () => {
    await mount(`<div data-controller="removal-list">${item(11)}
      <input id="ids" type="hidden" value="" data-removal-list-target="ids"></div>`);
    const button = $("remove-11");
    button.click();
    button.click();
    expect($("ids").value).toBe("11,");
  });
});
