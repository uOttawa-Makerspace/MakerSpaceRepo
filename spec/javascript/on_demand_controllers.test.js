// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application, Controller } from "@hotwired/stimulus";

const { toasts } = vi.hoisted(() => ({ toasts: [] }));
vi.mock("../../app/javascript/src/toast", () => ({
  showToast: (message, options) => toasts.push({ message, ...options }),
}));

const { registerOnDemand } =
  await import("../../app/javascript/src/on_demand_controllers.js");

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
const $ = (id) => document.getElementById(id);
const loadingShown = () =>
  document.documentElement.hasAttribute("data-controllers-loading");

async function start(html, files = loaders()) {
  document.body.innerHTML = html;
  application = Application.start();
  registerOnDemand(application, files);
  await settle();
  return files;
}

// A loader that fails its first download (a network drop, or a chunk gone
// after a deploy) and succeeds after that.
const failingOnce = () => {
  const lost = new TypeError("Failed to fetch dynamically imported module");
  const load = vi.fn(async () => ({ default: controller("table") }));
  load.mockRejectedValueOnce(lost);
  return { load, lost };
};

// Every observer an example starts, stopped after it, so that no page watcher
// of an earlier example acts on the document the next one uses.
const observers = [];
class StoppableObserver extends MutationObserver {
  constructor(callback) {
    super(callback);
    observers.push(this);
  }
}

beforeEach(() => {
  vi.stubGlobal("MutationObserver", StoppableObserver);
  document.documentElement.dataset.requestFailed = "Reload and retry";
  vi.spyOn(console, "error").mockImplementation(() => {});
});

afterEach(() => {
  application?.stop();
  observers.splice(0).forEach((observer) => observer.disconnect());
  document.body.innerHTML = "";
  connected.length = 0;
  toasts.length = 0;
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
    $("c").dataset.controller = "table";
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

  it("marks the page while a controller downloads", async () => {
    let arrive;
    const files = {
      "./table_controller.js": () =>
        new Promise((resolve) => {
          arrive = () => resolve({ default: controller("table") });
        }),
    };
    await start('<div id="g" data-controller="table"></div>', files);
    expect(loadingShown()).toBe(true);

    arrive();
    await settle();
    expect(loadingShown()).toBe(false);
    expect(connected).toEqual([["table", "g"]]);
  });

  describe("a download that fails", () => {
    it("is reported like a failed request and the page is no longer marked as loading", async () => {
      const { load, lost } = failingOnce();
      await start('<div id="h" data-controller="table"></div>', {
        "./table_controller.js": load,
      });

      expect(toasts).toEqual([{ message: "Reload and retry", type: "error" }]);
      expect(console.error).toHaveBeenCalledWith(lost);
      expect(loadingShown()).toBe(false);
      expect(connected).toEqual([]);
    });

    it("is tried again when an element naming the controller is added, and not before", async () => {
      const { load } = failingOnce();
      await start('<div id="h" data-controller="table"></div>', {
        "./table_controller.js": load,
      });
      await settle();
      expect(load).toHaveBeenCalledTimes(1);

      document.body.insertAdjacentHTML(
        "beforeend",
        '<div id="i" data-controller="table"></div>',
      );
      await settle();

      expect(load).toHaveBeenCalledTimes(2);
      expect(connected.map(([, id]) => id)).toEqual(["h", "i"]);
    });

    it("is not tried again for a change around an element that names it", async () => {
      const { load } = failingOnce();
      await start(
        '<div id="outer" data-controller="other"><div data-controller="table"></div><p id="p"></p></div>',
        { "./table_controller.js": load },
      );

      $("outer").dataset.controller = "other more";
      $("p").append(document.createElement("span"));
      await settle();

      expect(load).toHaveBeenCalledTimes(1);
    });
  });

  describe("watching the page", () => {
    // The page watcher of this example, told from Stimulus' own observers by
    // what it watches.
    const watchers = () =>
      vi
        .mocked(MutationObserver.prototype.observe)
        .mock.calls.flatMap((call, i) =>
          call[1]?.attributeFilter?.join() === "data-controller"
            ? [vi.mocked(MutationObserver.prototype.observe).mock.contexts[i]]
            : [],
        );
    const stopped = (watcher) =>
      vi
        .mocked(MutationObserver.prototype.disconnect)
        .mock.contexts.includes(watcher);

    beforeEach(() => {
      vi.spyOn(MutationObserver.prototype, "observe");
      vi.spyOn(MutationObserver.prototype, "disconnect");
    });

    it("does not start when there is nothing to load", async () => {
      await start('<div data-controller="table"></div>', {});
      expect(watchers()).toEqual([]);
    });

    it("stops once every controller is registered", async () => {
      await start(
        '<div data-controller="table"></div><div data-controller="admin--chart"></div>',
      );
      expect(watchers()).toHaveLength(1);
      expect(stopped(watchers()[0])).toBe(true);
    });

    it("goes on while a controller is still to load", async () => {
      await start('<div data-controller="table"></div>');
      expect(watchers()).toHaveLength(1);
      expect(stopped(watchers()[0])).toBe(false);
    });
  });
});
