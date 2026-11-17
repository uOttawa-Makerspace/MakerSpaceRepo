// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("../../../app/javascript/src/file_upload.js", () => ({}));
const toasts = vi.hoisted(() => []);
vi.mock("../../../app/javascript/src/toast", () => ({
  showToast: (message, options) => toasts.push({ message, ...options }),
}));

await import("../../../app/javascript/entrypoints/repositories.js");
const { tomSelectPreset } =
  await import("../../../app/javascript/src/tom_select_presets.js");

const $ = (id) => document.getElementById(id);
afterEach(() => {
  document.body.innerHTML = "";
});

// The new owner and add member search (the repository-user preset).
describe("repository user search", () => {
  const config = () => tomSelectPreset("repository-user");

  it("searches users by username, five at a time", () => {
    expect(config()).toMatchObject({
      searchField: ["username"],
      valueField: "id",
      labelField: "username",
      maxOptions: 5,
      searchPlaceholder: "Add Owner...",
      searchOnKeyUp: true,
    });
  });

  it("only asks the server once more than two characters are typed", () => {
    const { shouldLoad } = config();
    expect(shouldLoad("")).toBe(false);
    expect(shouldLoad("ab")).toBe(false);
    expect(shouldLoad("abc")).toBe(true);
  });

  const answer = (body, init = {}) =>
    vi.fn(async () => new Response(JSON.stringify(body), init));

  it("offers the id and username of each user the server finds", async () => {
    const fetchMock = answer({
      users: [
        { id: 4, username: "ann", name: "Ann" },
        { id: 7, username: "bob", email: "b@example.com" },
      ],
    });
    vi.stubGlobal("fetch", fetchMock);
    const callback = vi.fn();
    config().load("ann", callback);
    await vi.waitFor(() => expect(callback).toHaveBeenCalled());
    expect(fetchMock.mock.calls[0][0]).toBe(
      "/repositories/populate_users?search=ann",
    );
    expect(callback).toHaveBeenCalledWith([
      { id: 4, username: "ann" },
      { id: 7, username: "bob" },
    ]);
  });

  it("sends the typed text encoded, so spaces, & # and + reach the server", async () => {
    const fetchMock = answer({ users: [] });
    vi.stubGlobal("fetch", fetchMock);
    const callback = vi.fn();
    config().load("a b&c#d+e", callback);
    await vi.waitFor(() => expect(callback).toHaveBeenCalledWith([]));
    const url = new URL(fetchMock.mock.calls[0][0], "http://example.test");
    expect(url.pathname).toBe("/repositories/populate_users");
    expect([...url.searchParams]).toEqual([["search", "a b&c#d+e"]]);
  });

  it("shows the server's error and answers with no options when the search fails", async () => {
    toasts.length = 0;
    vi.stubGlobal(
      "fetch",
      answer({ error: "Search unavailable" }, { status: 500 }),
    );
    const callback = vi.fn();
    config().load("ann", callback);
    await vi.waitFor(() => expect(callback).toHaveBeenCalled());
    expect(callback).toHaveBeenCalledWith();
    expect(toasts).toEqual([{ message: "Search unavailable", type: "error" }]);
  });

  it("tells the user and answers with no options when the server is unreachable", async () => {
    toasts.length = 0;
    document.documentElement.dataset.requestNetwork = "Server unreachable";
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => {
        throw new TypeError("Failed to fetch");
      }),
    );
    const callback = vi.fn();
    config().load("ann", callback);
    await vi.waitFor(() => expect(callback).toHaveBeenCalled());
    expect(callback).toHaveBeenCalledWith();
    expect(toasts).toEqual([{ message: "Server unreachable", type: "error" }]);
    delete document.documentElement.dataset.requestNetwork;
  });

  it("treats an answer that is not JSON as a failed search", async () => {
    toasts.length = 0;
    document.documentElement.dataset.requestFailed = "Request failed";
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response("<html>sign in</html>")),
    );
    const callback = vi.fn();
    config().load("ann", callback);
    await vi.waitFor(() => expect(callback).toHaveBeenCalled());
    expect(callback).toHaveBeenCalledWith();
    expect(toasts).toEqual([{ message: "Request failed", type: "error" }]);
    delete document.documentElement.dataset.requestFailed;
  });
});

describe("project proposal select", () => {
  const render = () => tomSelectPreset("project-proposal").render;
  const escape = (s) => `[${s}]`;

  it("shows the proposal title with its semester in the list", () => {
    expect(render().option({ text: "Robot", semester: "Fall" }, escape))
      .toBe(`<div>
            <span>[Robot]</span>
            <br />
            <small class="text-muted">[Fall]</small>
            </div>`);
  });

  it("shows the chosen proposal title with its semester", () => {
    expect(render().item({ text: "Robot", semester: "Fall" }, escape))
      .toBe(`<span>
            [Robot]
            <br />
            <small class="text-muted">[Fall]</small>
            </span>`);
  });

  it("leaves the semester blank when a proposal has none", () => {
    const { option, item } = render();
    expect(option({ text: "Robot" }, escape)).toContain(
      '<small class="text-muted">[]</small>',
    );
    expect(item({ text: "Robot", semester: null }, escape)).toContain(
      '<small class="text-muted">[]</small>',
    );
  });
});

describe("repository password field", () => {
  it("shows the password section", () => {
    document.body.innerHTML = '<div id="pass" style="display:none"></div>';
    window.showPass();
    expect($("pass").style.display).toBe("block");
  });

  it("hides the password change and password sections when present", () => {
    document.body.innerHTML =
      '<div id="change_pass"></div><div id="pass"></div>';
    window.hidePass();
    expect($("change_pass").style.display).toBe("none");
    expect($("pass").style.display).toBe("none");
    document.body.innerHTML = "";
    expect(() => window.hidePass()).not.toThrow();
  });

  it("toggles the password field", () => {
    document.body.innerHTML =
      '<input id="password_repo_field" style="display:none">';
    window.togglePass();
    expect($("password_repo_field").style.display).toBe("block");
    window.togglePass();
    expect($("password_repo_field").style.display).toBe("none");
  });
});
