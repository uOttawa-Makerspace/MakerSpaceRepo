// @vitest-environment happy-dom
// The server user searches of the tom-select presets: each asks for exactly the text typed and offers the answer.
import { afterEach, describe, expect, it, vi } from "vitest";

const toasts = vi.hoisted(() => []);
vi.mock("../../../app/javascript/src/toast", () => ({
  showToast: (message, options) => toasts.push({ message, ...options }),
}));

const { tomSelectPreset } =
  await import("../../../app/javascript/src/tom_select_presets.js");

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
