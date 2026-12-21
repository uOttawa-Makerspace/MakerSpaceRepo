// @vitest-environment happy-dom
// @vitest-environment-options {"settings":{"handleDisabledFileLoadingAsSuccess":true,"enableIframePageLoading":true}}
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const $ = (id) => document.getElementById(id);

// Each example imports the script afresh over its page (its YouTube state is
// module-wide); the listeners it adds to the document are removed afterwards.
const documentListeners = [];
async function load(html, { readyState } = {}) {
  document.head.innerHTML = '<script type="application/json"></script>';
  document.body.innerHTML = html;
  vi.resetModules();
  if (readyState) {
    vi.spyOn(document, "readyState", "get").mockReturnValue(readyState);
  }
  const listen = vi.spyOn(document, "addEventListener");
  const module =
    await import("../../../app/javascript/entrypoints/carousel_thumbnails.js");
  documentListeners.push(...listen.mock.calls.map(([type, fn]) => [type, fn]));
  listen.mockRestore();
  return module;
}

const players = [];
class Player {
  constructor(id) {
    this.id = id;
    this.pauseVideo = vi.fn();
    players.push(this);
  }
}

beforeEach(() => {
  players.length = 0;
  delete window.YT;
  delete window.onYouTubeIframeAPIReady;
  HTMLElement.prototype.scrollIntoView = vi.fn();
});

afterEach(() => {
  for (const [type, fn] of documentListeners.splice(0)) {
    document.removeEventListener(type, fn);
  }
  delete window.YT;
});

const slide = (from, to) => {
  const event = new Event("slide.bs.carousel");
  Object.assign(event, { from, to });
  return event;
};

const CAROUSEL = `
  <div id="gallery" class="carousel slide">
    <div class="carousel-item"><iframe id="yt1" class="youtube-embed"></iframe></div>
    <div class="carousel-item"><img></div>
  </div>
  <button class="carousel-thumbnail active" data-bs-target="#gallery"></button>
  <button class="carousel-thumbnail" data-bs-target="#gallery"></button>
  <button class="carousel-control-next" data-bs-target="#gallery"></button>`;

const thumbs = () =>
  [...document.querySelectorAll(".carousel-thumbnail")].map((t) =>
    t.classList.contains("active"),
  );

describe("carousel thumbnails", () => {
  it("does nothing on a page without a carousel", async () => {
    await load("<p>no carousel</p>");
    expect(document.querySelectorAll("script")).toHaveLength(1);
  });

  it("adds the YouTube API script once before the first script of the page", async () => {
    await load(CAROUSEL);
    const scripts = document.querySelectorAll("script");
    expect(scripts).toHaveLength(2);
    expect(scripts[0].src).toBe("https://www.youtube.com/iframe_api");
    document.dispatchEvent(new Event("turbo:load"));
    expect(document.querySelectorAll("script")).toHaveLength(2);
  });

  it("wraps the embedded videos once the YouTube API says it is ready", async () => {
    await load(
      CAROUSEL +
        '<iframe class="youtube-embed"></iframe><iframe id="other"></iframe>',
    );
    window.YT = { Player };
    window.onYouTubeIframeAPIReady();
    expect(players.map((p) => p.id)).toEqual(["yt1"]);
    window.onYouTubeIframeAPIReady();
    expect(players).toHaveLength(1);
  });

  it("wraps the embedded videos at once when the API is already on the page, and wraps new ones on the next load", async () => {
    window.YT = { Player };
    await load(CAROUSEL);
    expect(players.map((p) => p.id)).toEqual(["yt1"]);
    expect(document.querySelectorAll("script")).toHaveLength(1);

    $("gallery").insertAdjacentHTML(
      "beforeend",
      '<div class="carousel-item"><iframe id="yt2" class="youtube-embed"></iframe></div>',
    );
    document.dispatchEvent(new Event("turbo:load"));
    expect(players.map((p) => p.id)).toEqual(["yt1", "yt2"]);
  });

  it("pauses the video of the slide left and highlights the thumbnail of the slide shown", async () => {
    window.YT = { Player };
    await load(CAROUSEL);
    $("gallery").dispatchEvent(slide(0, 1));
    expect(players[0].pauseVideo).toHaveBeenCalledTimes(1);
    expect(thumbs()).toEqual([false, true]);
    const shown = document.querySelectorAll(".carousel-thumbnail")[1];
    expect(shown.scrollIntoView).toHaveBeenCalledWith({
      behavior: "smooth",
      block: "nearest",
      inline: "center",
    });
    expect(
      document
        .querySelector(".carousel-control-next")
        .classList.contains("active"),
    ).toBe(false);
  });

  it("listens to each carousel once over later loads", async () => {
    window.YT = { Player };
    await load(CAROUSEL);
    document.dispatchEvent(new Event("turbo:load"));
    $("gallery").dispatchEvent(slide(0, 1));
    expect(players[0].pauseVideo).toHaveBeenCalledTimes(1);
  });

  it("leaves a video without a ready player alone", async () => {
    await load(CAROUSEL);
    expect(() => $("gallery").dispatchEvent(slide(0, 1))).not.toThrow();
    expect(thumbs()).toEqual([false, true]);
  });

  it("skips a player that cannot pause", async () => {
    window.YT = {
      Player: class {
        constructor(id) {
          players.push(this);
          this.id = id;
        }
      },
    };
    await load(CAROUSEL);
    expect(() => $("gallery").dispatchEvent(slide(0, 1))).not.toThrow();
    expect(players).toHaveLength(1);
  });

  it("clears every thumbnail when the slide shown has none, and ignores a slide left that is not there", async () => {
    await load(CAROUSEL);
    $("gallery").dispatchEvent(slide(5, 3));
    expect(thumbs()).toEqual([false, false]);
  });

  it("uses every thumbnail on the page for a carousel without an id", async () => {
    await load(`
      <div class="carousel slide"><div class="carousel-item"></div><div class="carousel-item"></div></div>
      <button class="carousel-thumbnail active"></button><button class="carousel-thumbnail"></button>`);
    document.querySelector(".carousel").dispatchEvent(slide(0, 1));
    expect(thumbs()).toEqual([false, true]);
  });

  it("falls back to every thumbnail on the page when none names the carousel", async () => {
    await load(`
      <div id="g" class="carousel slide"><div class="carousel-item"></div></div>
      <button class="carousel-thumbnail active" data-bs-target="#other"></button>
      <button class="carousel-thumbnail"></button>`);
    $("g").dispatchEvent(slide(0, 1));
    expect(thumbs()).toEqual([false, true]);
  });

  it("only pauses videos on a carousel without thumbnails", async () => {
    window.YT = { Player };
    await load(
      CAROUSEL.replace(
        /<button class="carousel-thumbnail[^>]*><\/button>/g,
        "",
      ),
    );
    $("gallery").dispatchEvent(slide(0, 1));
    expect(players[0].pauseVideo).toHaveBeenCalledTimes(1);
    expect(HTMLElement.prototype.scrollIntoView).not.toHaveBeenCalled();
  });

  it("waits for the document to finish loading when it is still loading", async () => {
    await load(CAROUSEL, { readyState: "loading" });
    expect(document.querySelectorAll("script")).toHaveLength(1);
    document.dispatchEvent(new Event("DOMContentLoaded"));
    expect(document.querySelectorAll("script")).toHaveLength(2);
    expect($("gallery").dataset.thumbnailsInitialized).toBe("true");
  });

  it("pauses nothing when given no slide", async () => {
    const { pauseAllYTPlayersIn } = await load("<p></p>");
    expect(() => pauseAllYTPlayersIn(undefined)).not.toThrow();
  });
});
