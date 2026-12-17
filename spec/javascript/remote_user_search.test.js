// @vitest-environment happy-dom
// The server user searches of the tom-select presets: each asks for exactly the text typed and offers the answer.
import { afterEach, describe, expect, it, vi } from "vitest";

const toasts = vi.hoisted(() => []);
vi.mock("../../app/javascript/src/toast", () => ({
  showToast: (message, options) => toasts.push({ message, ...options }),
}));

const { remoteUserSearch } =
  await import("../../app/javascript/src/remote_user_search.js");
const { tomSelectPreset } =
  await import("../../app/javascript/src/tom_select_presets.js");

afterEach(() => {
  vi.unstubAllGlobals();
  toasts.length = 0;
});

// A fetch whose answers are given by hand, by the text searched for.
function manualFetch() {
  const pending = {};
  const fetchMock = vi.fn(
    (url) =>
      new Promise((resolve) => {
        const query = new URL(url, "http://x").searchParams.get("search");
        pending[query] = () =>
          resolve(
            new Response(
              JSON.stringify({ users: [{ id: query, name: query }] }),
            ),
          );
      }),
  );
  vi.stubGlobal("fetch", fetchMock);
  return { pending, fetchMock };
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

describe.each(["user-search", "kit-user"])("%s server search", (name) => {
  const preset = () => tomSelectPreset(name, document.createElement("select"));
  const picker = () => ({ clearOptions: vi.fn(), loadedSearches: {} });

  it("offers the answers one after the other when they come in order", async () => {
    const { pending } = manualFetch();
    const { load } = preset();
    const callback = vi.fn();
    const ts = picker();
    load.call(ts, "ab", callback);
    pending.ab();
    await settle();
    load.call(ts, "abc", callback);
    pending.abc();
    await settle();
    expect(callback.mock.calls.map(([users]) => users[0].name)).toEqual([
      "ab",
      "abc",
    ]);
  });

  it("answers a failed search with no options and an error toast", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response("{}", { status: 500 })),
    );
    const callback = vi.fn();
    preset().load.call(picker(), "ab", callback);
    await vi.waitFor(() => expect(callback).toHaveBeenCalledWith());
    expect(toasts.map((t) => t.type)).toEqual(["error"]);
  });
});

describe("a slow answer to an older text", () => {
  it.each(["user-search", "kit-user"])(
    "does not replace the answer to the text now typed in the %s search",
    async (name) => {
      const { pending } = manualFetch();
      const { load } = tomSelectPreset(name, document.createElement("select"));
      const callback = vi.fn();
      const ts = { clearOptions: vi.fn(), loadedSearches: {} };
      load.call(ts, "ab", callback);
      load.call(ts, "abc", callback);
      pending.abc();
      await settle();
      pending.ab();
      await settle();
      const offered = callback.mock.calls
        .map(([users]) => users)
        .filter(Boolean)
        .flat()
        .map((user) => user.name);
      expect(offered).toEqual(["abc"]);
    },
  );
});

describe("remoteUserSearch", () => {
  it("searches from the minimum length", () => {
    const { shouldLoad } = remoteUserSearch({ minLength: 2 });
    expect(shouldLoad("a")).toBe(false);
    expect(shouldLoad("ab")).toBe(true);
  });

  it("offers the answer for the text asked, with the picker", async () => {
    const offer = vi.fn(() => ["x"]);
    const { load } = remoteUserSearch({
      minLength: 2,
      request: async () => ["a"],
      offer,
    });
    const picker = {};
    const callback = vi.fn();
    load.call(picker, "ab", callback);
    await settle();
    expect(offer).toHaveBeenCalledWith(["a"], "ab", picker);
    expect(callback).toHaveBeenCalledWith(["x"]);
  });

  it("answers with no options and forgets the search when there is no answer", async () => {
    const { load } = remoteUserSearch({
      minLength: 2,
      request: async () => null,
      offer: vi.fn(),
    });
    const picker = { loadedSearches: { ab: true } };
    const callback = vi.fn();
    load.call(picker, "ab", callback);
    await settle();
    expect(callback).toHaveBeenCalledWith();
    expect(picker.loadedSearches).toEqual({});
  });

  it("tells the failure to onError, or only answers with no options without one", async () => {
    const error = new Error("offline");
    const onError = vi.fn();
    for (const handler of [onError, undefined]) {
      const { load } = remoteUserSearch({
        minLength: 2,
        request: () => Promise.reject(error),
        onError: handler,
      });
      const callback = vi.fn();
      load.call({}, "ab", callback);
      await settle();
      expect(callback).toHaveBeenCalledWith();
    }
    expect(onError).toHaveBeenCalledOnce();
    expect(onError).toHaveBeenCalledWith(error);
  });

  it("does not ask when the wanted text is no longer the query", async () => {
    const request = vi.fn();
    const { load } = remoteUserSearch({
      minLength: 2,
      request,
      current: () => "other",
    });
    const callback = vi.fn();
    load.call({}, "ab", callback);
    expect(request).not.toHaveBeenCalled();
    expect(callback).toHaveBeenCalledWith();
  });

  it("answers with no options and tells onError once when offering the answer throws", async () => {
    const error = new Error("no users");
    const onError = vi.fn();
    const { load } = remoteUserSearch({
      minLength: 2,
      request: async () => ({}),
      offer: () => {
        throw error;
      },
      onError,
    });
    const callback = vi.fn();
    load.call({}, "ab", callback);
    await settle();
    expect(onError).toHaveBeenCalledExactlyOnceWith(error);
    expect(callback).toHaveBeenCalledExactlyOnceWith();
  });

  it("calls the callback once when the callback itself throws", async () => {
    const onError = vi.fn();
    const { load } = remoteUserSearch({
      minLength: 2,
      request: async () => ["a"],
      offer: (answer) => answer,
      onError,
    });
    const callback = vi.fn(() => {
      throw new Error("callback broke");
    });
    load.call({}, "ab", callback);
    await settle();
    expect(callback).toHaveBeenCalledTimes(1);
    expect(onError).toHaveBeenCalledTimes(1);
  });
});
