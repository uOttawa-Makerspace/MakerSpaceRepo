// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

const rendered = [];
vi.mock("@hotwired/turbo-rails", () => ({
  Turbo: { renderStreamMessage: (html) => rendered.push(html) },
}));

const { default: StreamRefresh } =
  await import("../../../app/javascript/controllers/stream_refresh_controller.js");

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

// A page with a live stream source, as turbo_stream_from renders it.
async function boot(sourceAttributes = "") {
  document.body.innerHTML = `<div data-controller="stream-refresh" data-stream-refresh-url-value="/tables">
    <turbo-cable-stream-source channel="Turbo::StreamsChannel" ${sourceAttributes}></turbo-cable-stream-source>
  </div>`;
  application = Application.start();
  application.register("stream-refresh", StreamRefresh);
  await settle();
  return document.querySelector("turbo-cable-stream-source");
}

function stubFetch(response) {
  const fetch = vi.fn(async () => response);
  vi.stubGlobal("fetch", fetch);
  return fetch;
}

const update = { ok: true, text: async () => "<turbo-stream></turbo-stream>" };

afterEach(() => {
  application.stop();
  document.body.innerHTML = "";
  rendered.length = 0;
});

describe("stream-refresh", () => {
  it("loads the stream's update once when the subscription is confirmed", async () => {
    const fetch = stubFetch(update);
    const source = await boot();
    expect(fetch).not.toHaveBeenCalled();

    source.setAttribute("connected", "");
    await settle();

    expect(fetch).toHaveBeenCalledTimes(1);
    expect(fetch).toHaveBeenCalledWith("/tables", {
      headers: { Accept: "text/vnd.turbo-stream.html" },
    });
    expect(rendered).toEqual(["<turbo-stream></turbo-stream>"]);
  });

  it("loads the update once when the subscription was confirmed before the controller attached", async () => {
    const fetch = stubFetch(update);
    await boot("connected");
    await settle();

    expect(fetch).toHaveBeenCalledTimes(1);
    expect(rendered).toEqual(["<turbo-stream></turbo-stream>"]);
  });

  it("loads the update once per connection when the first was confirmed before the controller attached", async () => {
    const fetch = stubFetch(update);
    const source = await boot("connected");
    await settle();
    await settle();
    expect(fetch).toHaveBeenCalledTimes(1);

    source.removeAttribute("connected");
    await settle();
    source.setAttribute("connected", "");
    await settle();

    expect(fetch).toHaveBeenCalledTimes(2);
    expect(rendered).toHaveLength(2);
  });

  it("loads it again when the subscription is confirmed again, and not when it is lost", async () => {
    const fetch = stubFetch(update);
    const source = await boot();

    source.setAttribute("connected", "");
    await settle();
    source.removeAttribute("connected");
    await settle();
    expect(fetch).toHaveBeenCalledTimes(1);

    source.setAttribute("connected", "");
    await settle();
    expect(fetch).toHaveBeenCalledTimes(2);
  });

  it("renders nothing when the update is refused", async () => {
    stubFetch({ ok: false, text: async () => "refused" });
    const source = await boot();

    source.setAttribute("connected", "");
    await settle();

    expect(rendered).toEqual([]);
  });

  it("drops a load that a broadcast overtook, and keeps one no broadcast overtook", async () => {
    let answer;
    const fetch = vi.fn(
      () =>
        new Promise((resolve) => {
          answer = () => resolve(update);
        }),
    );
    vi.stubGlobal("fetch", fetch);
    const source = await boot();

    source.setAttribute("connected", "");
    await settle();
    source.dispatchEvent(
      new MessageEvent("message", { data: "<turbo-stream></turbo-stream>" }),
    );
    answer();
    await settle();
    expect(rendered).toEqual([]);

    source.removeAttribute("connected");
    await settle();
    source.setAttribute("connected", "");
    await settle();
    answer();
    await settle();
    expect(rendered).toEqual(["<turbo-stream></turbo-stream>"]);
  });

  it("stops following the stream when the controller leaves its element", async () => {
    const fetch = stubFetch(update);
    const source = await boot();

    source.parentElement.removeAttribute("data-controller");
    await settle();
    source.setAttribute("connected", "");
    await settle();

    expect(fetch).not.toHaveBeenCalled();
  });
});
