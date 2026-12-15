// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Application, Controller } from "@hotwired/stimulus";
import { registerOnDemand } from "../../app/javascript/src/on_demand_controllers.js";

const connected = [];
const controller = (name) =>
  class extends Controller {
    connect() {
      connected.push([name, this.element.id]);
    }
  };

let application;
const loaders = () => ({
  "./table_controller.js": vi.fn(async () => ({
    default: controller("table"),
  })),
  "./admin/chart_controller.js": vi.fn(async () => ({
    default: controller("admin--chart"),
  })),
});
const settle = async () => {
  await new Promise((resolve) => setTimeout(resolve, 0));
  await new Promise((resolve) => setTimeout(resolve, 0));
};

async function start(html, files = loaders()) {
  document.body.innerHTML = html;
  application = Application.start();
  registerOnDemand(application, files);
  await settle();
  return files;
}

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
  connected.length = 0;
});

describe("registerOnDemand", () => {
  it("loads nothing for a page that names none of its controllers", async () => {
    const files = await start('<div data-controller="other"></div>');
    expect(files["./table_controller.js"]).not.toHaveBeenCalled();
    expect(files["./admin/chart_controller.js"]).not.toHaveBeenCalled();
  });

  it("registers a controller the served page names, by its Stimulus identifier", async () => {
    const files = await start(
      '<div id="a" data-controller="other admin--chart"></div>',
    );
    expect(connected).toEqual([["admin--chart", "a"]]);
    expect(files["./table_controller.js"]).not.toHaveBeenCalled();
  });

  it("registers a controller an element added later names", async () => {
    await start("<main></main>");
    document.querySelector("main").innerHTML =
      '<section><div id="b" data-controller="table"></div></section>';
    await settle();
    expect(connected).toEqual([["table", "b"]]);
  });

  it("registers a controller an element is given later", async () => {
    await start('<div id="c"></div>');
    document.getElementById("c").dataset.controller = "table";
    await settle();
    expect(connected).toEqual([["table", "c"]]);
  });

  it("loads each controller once however many elements name it", async () => {
    const files = await start(
      '<div id="d" data-controller="table"></div><div id="e" data-controller="table"></div>',
    );
    document.body.insertAdjacentHTML(
      "beforeend",
      '<div id="f" data-controller="table"></div>',
    );
    await settle();
    expect(files["./table_controller.js"]).toHaveBeenCalledTimes(1);
    expect(connected.map(([, id]) => id)).toEqual(["d", "e", "f"]);
  });

  it("ignores text added to the page", async () => {
    const files = await start("<p></p>");
    document.querySelector("p").append("words");
    await settle();
    expect(files["./table_controller.js"]).not.toHaveBeenCalled();
  });
});
