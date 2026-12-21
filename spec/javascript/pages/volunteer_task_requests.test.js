// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const $ = (id) => document.getElementById(id);

const documentListeners = [];
async function load(html) {
  document.body.innerHTML = html;
  vi.resetModules();
  const listen = vi.spyOn(document, "addEventListener");
  await import("../../../app/javascript/entrypoints/volunteer_task_requests.js");
  documentListeners.push(...listen.mock.calls.map(([type, fn]) => [type, fn]));
  listen.mockRestore();
  document.dispatchEvent(new Event("turbo:load"));
}

let fetchMock;
beforeEach(() => {
  window.happyDOM.setURL("http://localhost/volunteer_task_requests?x=1");
  fetchMock = vi.fn(async () => new Response("<p>found</p>"));
  vi.stubGlobal("fetch", fetchMock);
});

afterEach(() => {
  for (const [type, fn] of documentListeners.splice(0)) {
    document.removeEventListener(type, fn);
  }
});

const TABS = `
  <div id="volunteerTaskRequestsIndex">
    <ul id="requestStatusTabs">
      <button id="processed" data-bs-toggle="pill" data-tab-name="processed"></button>
      <button id="unnamed" data-bs-toggle="pill"></button>
      <button id="other" data-bs-toggle="tab" data-tab-name="other"></button>
    </ul>
  </div>`;

const shown = (id) => $(id).dispatchEvent(new Event("shown.bs.tab"));

describe("volunteer task requests page", () => {
  it("names the shown tab in the address, keeping the other parameters", async () => {
    await load(TABS);
    shown("processed");
    expect(window.location.search).toBe("?x=1&tab=processed");
  });

  it("names a tab without a name as the pending tab", async () => {
    await load(TABS);
    shown("unnamed");
    expect(new URL(window.location.href).searchParams.get("tab")).toBe(
      "pending",
    );
  });

  it("leaves tabs that are not pills out", async () => {
    await load(TABS);
    shown("other");
    expect(window.location.search).toBe("?x=1");
  });

  it("does nothing on another page", async () => {
    await load('<input id="search_pending">');
    vi.useFakeTimers();
    $("search_pending").dispatchEvent(new Event("input"));
    await vi.advanceTimersByTimeAsync(400);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("searches once for the last text typed within the pause, with the text encoded", async () => {
    vi.useFakeTimers();
    await load(`<div id="volunteerTaskRequestsIndex">
      <input id="search_pending"><div class="pending-requests">old</div></div>`);
    const input = $("search_pending");
    input.value = "a";
    input.dispatchEvent(new Event("input"));
    await vi.advanceTimersByTimeAsync(200);
    input.value = "a b&c";
    input.dispatchEvent(new Event("input"));
    await vi.advanceTimersByTimeAsync(299);
    expect(fetchMock).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(1);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(fetchMock.mock.calls[0][0]).toBe(
      "/volunteer_task_requests/search_pending?search_pending=a%20b%26c",
    );
    expect(fetchMock.mock.calls[0][1].headers).toEqual({ Accept: "text/html" });
    await vi.waitFor(() =>
      expect(document.querySelector(".pending-requests").innerHTML).toBe(
        "<p>found</p>",
      ),
    );
  });

  it("searches the processed history on its own path", async () => {
    vi.useFakeTimers();
    await load(`<div id="volunteerTaskRequestsIndex">
      <input id="search_processed"><div class="processed-requests">old</div></div>`);
    $("search_processed").value = "x";
    $("search_processed").dispatchEvent(new Event("input"));
    await vi.advanceTimersByTimeAsync(300);
    expect(fetchMock.mock.calls[0][0]).toBe(
      "/volunteer_task_requests/search_processed?search_processed=x",
    );
    await vi.waitFor(() =>
      expect(document.querySelector(".processed-requests").innerHTML).toBe(
        "<p>found</p>",
      ),
    );
  });

  it("drops the results when the page has no list to show them in", async () => {
    vi.useFakeTimers();
    await load(
      `<div id="volunteerTaskRequestsIndex"><input id="search_pending"></div>`,
    );
    $("search_pending").dispatchEvent(new Event("input"));
    await vi.advanceTimersByTimeAsync(300);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(10);
    expect($("volunteerTaskRequestsIndex").textContent.trim()).toBe("");
  });
});
