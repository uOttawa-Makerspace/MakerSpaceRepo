// @vitest-environment happy-dom
import { describe, expect, it } from "vitest";

await import("../../../app/javascript/entrypoints/volunteer_tasks.js");

const $ = (id) => document.getElementById(id);
const load = (html) => {
  document.body.innerHTML = html;
  document.dispatchEvent(new Event("turbo:load"));
};

describe("task form images", () => {
  // the edit form's image card: the remove button sits in the card footer
  const imageCard = (id) =>
    `<div class="image-item" id="card-${id}"><div class="card"><img alt=""><div class="card-footer"><a class="image-remove" id="remove-${id}" data-photo-id="${id}"></a></div></div></div>`;

  it("collects the photo ids of removed images and drops them from the page", () => {
    load(`<div id="image-container">${imageCard(11)}${imageCard(12)}
      <input id="deleteimages" value=""></div>`);
    const event = new Event("click", { cancelable: true, bubbles: true });
    document.getElementById("remove-11").dispatchEvent(event);
    document.getElementById("remove-12").click();
    expect($("deleteimages").value).toBe("11,12,");
    expect(event.defaultPrevented).toBe(true);
    expect(document.querySelectorAll(".image-item, img")).toHaveLength(0);
    expect($("image-container").contains($("deleteimages"))).toBe(true);
  });

  it("records a remove button outside an image card and removes nothing", () => {
    load(
      `<input id="deleteimages" value=""><div id="box"><a class="image-remove" id="remove-11" data-photo-id="11"></a></div>`,
    );
    $("remove-11").click();
    expect($("deleteimages").value).toBe("11,");
    expect($("box")).not.toBeNull();
  });

  it("removes an image on a form without the hidden list", () => {
    load(imageCard(11));
    document.getElementById("remove-11").click();
    expect($("card-11")).toBeNull();
  });

  it("leaves a completed task toggle alone, as no page has one", () => {
    load(`<button id="task-hider">Hide Completed Task</button>
      <table><tr completed="completed" id="done"></tr></table>`);
    $("task-hider").click();
    expect($("done").classList.contains("d-none")).toBe(false);
    expect($("task-hider").innerHTML).toBe("Hide Completed Task");
  });

  it("binds each page control once when the same page loads a second time", () => {
    load(`<input id="deleteimages" value="">${imageCard(11)}`);
    document.dispatchEvent(new Event("turbo:load"));
    $("remove-11").click();
    expect($("deleteimages").value).toBe("11,");
  });

  it("binds the copies of the controls on a page restored from the cache", () => {
    load(`<input id="deleteimages" value="">${imageCard(11)}`);
    document.body.replaceWith(document.body.cloneNode(true));
    document.dispatchEvent(new Event("turbo:load"));
    $("remove-11").click();
    expect($("deleteimages").value).toBe("11,");
  });

  it("does nothing on a page without the task controls", () => {
    expect(() => load("<p>nothing here</p>")).not.toThrow();
  });
});
