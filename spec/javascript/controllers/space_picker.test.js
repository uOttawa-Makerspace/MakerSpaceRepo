// @vitest-environment happy-dom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

const toasts = [];
vi.mock("../../../app/javascript/src/csrf", () => ({
  csrfHeaders: (h) => ({ ...h, "X-CSRF-Token": "tok" }),
}));
vi.mock("../../../app/javascript/src/toast", () => ({
  showToast: (message, options) => toasts.push({ message, options }),
}));

const { default: SpacePicker } =
  await import("../../../app/javascript/controllers/space_picker_controller.js");

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const reload = vi.fn();
let application;

async function mount(href = "http://localhost/staff_dashboard") {
  Object.defineProperty(window, "location", {
    configurable: true,
    value: { href, reload },
  });
  document.body.innerHTML = `<select id="set_space_id" data-controller="space-picker" data-action="change->space-picker#change">
    <option value="3">Alpha</option><option value="12" selected>Beta</option></select>`;
  application = Application.start();
  application.register("space-picker", SpacePicker);
  await settle();
  document
    .getElementById("set_space_id")
    .dispatchEvent(new Event("change", { bubbles: true }));
  await settle();
}

const respond = (response) => {
  const fetchMock = vi.fn(async () => response);
  vi.stubGlobal("fetch", fetchMock);
  return fetchMock;
};

beforeEach(() => {
  toasts.length = 0;
  reload.mockClear();
  document.documentElement.dataset.requestFailed = "Could not change space";
  document.documentElement.dataset.requestNetwork = "Server unreachable";
  vi.spyOn(console, "error").mockImplementation(() => {});
});

afterEach(() => {
  application.stop();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe("space picker controller", () => {
  it("sends the space and which page it was chosen on, then reloads", async () => {
    const fetchMock = respond({ ok: true, text: async () => "{}" });
    await mount("http://localhost/staff/training_sessions?x=shifts");
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("/staff_dashboard/change_space");
    expect(init.method).toBe("PUT");
    expect(init.credentials).toBe("include");
    expect(init.headers["X-CSRF-Token"]).toBe("tok");
    expect(JSON.parse(init.body)).toEqual({
      space_id: "12",
      training: true,
      questions: false,
      shifts: true,
    });
    expect(reload).toHaveBeenCalled();
  });

  it("flags the question bank page", async () => {
    const fetchMock = respond({ ok: true, text: async () => "{}" });
    await mount("http://localhost/questions");
    expect(JSON.parse(fetchMock.mock.calls[0][1].body)).toMatchObject({
      training: false,
      questions: true,
      shifts: false,
    });
  });

  it("shows the server's error message and stays on the page when the change is refused", async () => {
    respond({
      ok: false,
      text: async () => JSON.stringify({ error: "Not allowed" }),
    });
    await mount();
    expect(toasts).toEqual([
      { message: "Not allowed", options: { type: "error" } },
    ]);
    expect(reload).not.toHaveBeenCalled();
  });

  it("falls back to a general message when the refusal has no usable body", async () => {
    respond({ ok: false, text: async () => "<html>" });
    await mount();
    expect(toasts.map((t) => t.message)).toEqual(["Could not change space"]);
    expect(reload).not.toHaveBeenCalled();
  });

  it("tells the user when the request fails outright", async () => {
    vi.stubGlobal("fetch", () => Promise.reject(new Error("offline")));
    await mount();
    expect(toasts).toEqual([
      { message: "Server unreachable", options: { type: "error" } },
    ]);
    expect(reload).not.toHaveBeenCalled();
  });
});
