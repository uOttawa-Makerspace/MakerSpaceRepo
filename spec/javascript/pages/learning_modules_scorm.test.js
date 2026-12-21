// @vitest-environment happy-dom
// @vitest-environment-options {"settings":{"enableIframePageLoading":true}}
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const apis = [];
let loadError = null;
function fakeApi(version) {
  return class {
    constructor(settings) {
      this.version = version;
      this.settings = settings;
      this.loaded = [];
      apis.push(this);
    }
    loadFromFlattenedJSON(data) {
      if (loadError) throw loadError;
      this.loaded.push(data);
    }
  };
}
vi.mock("scorm-again", () => ({
  Scorm12API: fakeApi("1.2"),
  Scorm2004API: fakeApi("2004"),
}));
vi.mock("../../../app/javascript/src/scorm_commit_service", () => ({
  ScormCommitService: class {
    constructor(options) {
      this.options = options;
    }
  },
}));

const documentListeners = [];
async function load(html, { readyState } = {}) {
  document.body.innerHTML = html;
  vi.resetModules();
  if (readyState) {
    vi.spyOn(document, "readyState", "get").mockReturnValue(readyState);
  }
  const listen = vi.spyOn(document, "addEventListener");
  await import("../../../app/javascript/entrypoints/learning_modules_scorm.js");
  documentListeners.push(...listen.mock.calls.map(([type, fn]) => [type, fn]));
  listen.mockRestore();
}

beforeEach(() => {
  apis.length = 0;
  loadError = null;
  delete window.API;
  delete window.API_1484_11;
});

afterEach(() => {
  for (const [type, fn] of documentListeners.splice(0)) {
    document.removeEventListener(type, fn);
  }
});

const frame = (attrs) =>
  `<iframe data-learning-module-id="9" data-src="about:blank#sco" ${attrs}></iframe>`;
const iframe = () => document.querySelector("iframe");

describe("SCORM player", () => {
  it("does nothing on a page without a module frame", async () => {
    await load("<iframe></iframe>");
    expect(apis).toHaveLength(0);
    expect(window.API).toBeUndefined();
  });

  it("gives the module both SCORM APIs, committing to its own address, then loads it", async () => {
    await load(frame(""));
    const [scorm2004, scorm12] = apis;
    expect(window.API_1484_11).toBe(scorm2004);
    expect(window.API).toBe(scorm12);
    expect(scorm2004.version).toBe("2004");
    for (const api of apis) {
      expect(api.settings).toMatchObject({
        dataCommitFormat: "flattened",
        autocommit: true,
        autocommitSeconds: 15,
        lmsCommitUrl: "/learning_area/9/scorm_commit",
        logLevel: "WARN",
      });
      expect(api.loaded).toEqual([]);
    }
    expect(scorm2004.settings.httpService.options).toEqual({
      commitFailureCode: 391,
    });
    expect(scorm12.settings.httpService.options).toEqual({
      commitFailureCode: 101,
    });
    expect(iframe().src).toBe("about:blank#sco");
  });

  it("restores the saved progress into both APIs", async () => {
    await load(frame(`data-cmi='{"cmi.location":"p3"}'`));
    expect(apis.map((api) => api.loaded)).toEqual([
      [{ "cmi.location": "p3" }],
      [{ "cmi.location": "p3" }],
    ]);
  });

  it("starts afresh when the saved progress is empty", async () => {
    await load(frame(`data-cmi="{}"`));
    expect(apis.map((api) => api.loaded)).toEqual([[], []]);
  });

  it("starts afresh and logs when the saved progress is not JSON", async () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    await load(frame(`data-cmi="{oops"`));
    expect(error).toHaveBeenCalledWith(
      "Failed to parse CMI JSON data:",
      expect.any(SyntaxError),
    );
    expect(apis.map((api) => api.loaded)).toEqual([[], []]);
    expect(window.API).toBe(apis[1]);
  });

  it("still opens the module and warns when an API refuses the saved progress", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    loadError = new Error("bad element");
    await load(frame(`data-cmi='{"cmi.x":"1"}'`));
    expect(warn).toHaveBeenCalledWith(
      "Could not load previous CMI state:",
      loadError,
    );
    expect(window.API_1484_11).toBe(apis[0]);
    expect(iframe().src).toBe("about:blank#sco");
  });

  it("keeps a frame that already has its address", async () => {
    await load(frame(`src="about:blank#own"`));
    expect(iframe().src).toBe("about:blank#own");
  });

  it("keeps a frame without a delayed address as it is", async () => {
    await load(`<iframe data-learning-module-id="9"></iframe>`);
    expect(iframe().getAttribute("src")).toBeNull();
  });

  it("sets up again on every Turbo load", async () => {
    await load(frame(""));
    document.dispatchEvent(new Event("turbo:load"));
    expect(apis).toHaveLength(4);
    expect(window.API).toBe(apis[3]);
  });

  it("waits for the document to finish loading when it is still loading", async () => {
    await load(frame(""), { readyState: "loading" });
    expect(apis).toHaveLength(0);
    document.dispatchEvent(new Event("DOMContentLoaded"));
    expect(apis).toHaveLength(2);
  });
});
