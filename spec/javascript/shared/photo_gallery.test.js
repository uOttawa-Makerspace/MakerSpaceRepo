// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

const lightboxes = [];
vi.mock("photoswipe/lightbox", () => ({
  default: class {
    constructor(options) {
      this.options = options;
      this.filters = {};
      this.loadAndOpen = vi.fn();
      this.init = vi.fn();
      lightboxes.push(this);
    }
    addFilter(name, fn) {
      this.filters[name] = fn;
    }
  },
}));
vi.mock("photoswipe", () => ({ default: "the PhotoSwipe module" }));
vi.mock("photoswipe/style.css", () => ({}));

await import("../../../app/javascript/src/photo_gallery.js");

const load = () => document.dispatchEvent(new Event("turbo:load"));

beforeEach(() => {
  lightboxes.length = 0;
  document.body.innerHTML = "";
});

describe("photo gallery", () => {
  it("sets up a lightbox over the gallery's images on every page load", () => {
    load();
    expect(lightboxes).toHaveLength(1);
    expect(lightboxes[0].options).toMatchObject({
      gallery: "#photo-slide",
      children: "img",
      bgOpacity: 0.7,
      wheelToZoom: true,
      hideAnimationDuration: 0,
      showAnimationDuration: 0,
      zoomAnimationDuration: 100,
    });
    expect(lightboxes[0].init).toHaveBeenCalledTimes(1);
    load();
    expect(lightboxes).toHaveLength(2);
  });

  it("loads PhotoSwipe itself only when the lightbox asks for it", async () => {
    load();
    const module = await lightboxes[0].options.pswpModule();
    expect(module.default).toBe("the PhotoSwipe module");
  });

  it("shows each image's full-size source and size, or its own source without one", () => {
    load();
    const itemData = lightboxes[0].filters.itemData;
    const full = document.createElement("img");
    full.src = "http://localhost/thumb.jpg";
    full.dataset.src = "/full.jpg";
    full.dataset.width = "800";
    full.dataset.height = "600";
    expect(itemData({ element: full }, 0)).toEqual({
      src: "/full.jpg",
      width: "800",
      height: "600",
    });
    const plain = document.createElement("img");
    plain.src = "http://localhost/only.jpg";
    expect(itemData({ element: plain }, 1)).toEqual({
      src: "http://localhost/only.jpg",
      width: undefined,
      height: undefined,
    });
  });

  it("opens the lightbox at the first image when the big image is clicked", () => {
    document.body.innerHTML = '<div id="show-photo"><img></div>';
    load();
    document.querySelector("#show-photo img").click();
    expect(lightboxes[0].loadAndOpen).toHaveBeenCalledWith(0);
  });
});
