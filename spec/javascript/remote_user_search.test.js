import { describe, expect, it, vi } from "vitest";

import { remoteUserSearch } from "../../app/javascript/src/remote_user_search.js";

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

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
});
