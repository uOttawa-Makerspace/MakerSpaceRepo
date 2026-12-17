// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

const toasts = vi.hoisted(() => []);
vi.mock("../../../app/javascript/src/toast", () => ({
  showToast: (message, options) => toasts.push({ message, ...options }),
}));

const { default: TomSelectController } =
  await import("../../../app/javascript/controllers/tom_select_controller.js");
const { removeTomSelect } =
  await import("../../../app/javascript/src/tom_select.js");
const { tomSelectPreset } =
  await import("../../../app/javascript/src/tom_select_presets.js");
const { default: UserFastsearch } =
  await import("../../../app/javascript/controllers/user_fastsearch_controller.js");

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const $ = (id) => document.getElementById(id);

async function mount(html) {
  document.body.innerHTML = html;
  application = Application.start();
  application.register("tom-select", TomSelectController);
  application.register("user-fastsearch", UserFastsearch);
  await settle();
}

// Draws the page again, as a Turbo visit or restore does.
async function redraw(html) {
  document.body.innerHTML = html;
  await settle();
}

const answer = (body) => vi.fn(async () => new Response(JSON.stringify(body)));

// Types the query into the picker's search box and waits out its input and
// load throttles.
function type(select, query) {
  const input = select.tomselect.control_input;
  input.value = query;
  input.dispatchEvent(new Event("input"));
  const { refreshThrottle, loadThrottle } = select.tomselect.settings;
  vi.advanceTimersByTime(refreshThrottle + loadThrottle);
}

afterEach(() => {
  application?.stop();
  toasts.length = 0;
  vi.useRealTimers();
  vi.unstubAllGlobals();
  document.body.innerHTML = "";
});

const attr = (value) => JSON.stringify(value).replaceAll('"', "&quot;");
const select = (id, data = "", inner = '<option value="1">One</option>') =>
  `<select id="${id}" data-controller="tom-select" ${data}>${inner}</select>`;

describe("tom-select controller", () => {
  it("builds a picker with the settings the select gives", async () => {
    await mount(
      select(
        "s",
        `multiple data-tom-select-options-value="${attr({ maxItems: 5, plugins: ["remove_button"] })}"`,
      ),
    );
    const { settings, plugins } = $("s").tomselect;
    expect(settings.maxItems).toBe(5);
    expect(Object.keys(plugins.loaded)).toEqual(["remove_button"]);
  });

  it("builds a picker with TomSelect's own settings when the select gives none", async () => {
    await mount(select("s"));
    expect($("s").tomselect.settings.maxItems).toBe(1);
    expect($("s").classList.contains("tomselected")).toBe(true);
  });

  it("lets the select's own settings win over its preset", async () => {
    await mount(
      select(
        "s",
        `data-tom-select-preset-value="kit-user" data-tom-select-options-value="${attr({ maxOptions: 9 })}"`,
      ),
    );
    expect($("s").tomselect.settings.maxOptions).toBe(9);
    expect($("s").tomselect.settings.labelField).toBe("name");
  });

  it("removes the picker and its markup when the select leaves the page", async () => {
    await mount(`<div id="page">${select("s")}</div>`);
    const kept = $("s");
    await redraw("<p>another page</p>");
    expect(kept.tomselect).toBeUndefined();
    expect(kept.classList.contains("tomselected")).toBe(false);
  });

  it("leaves the select holding what was picked when the picker is removed", async () => {
    await mount(
      `<div id="page">${select("s", 'data-tom-select-options-value="{&quot;maxItems&quot;:null}" multiple', '<option value="1">One</option><option value="2">Two</option>')}</div>`,
    );
    const kept = $("s");
    kept.tomselect.addOption({ value: "found", text: "Found by search" });
    kept.tomselect.setValue(["2", "found"]);
    await redraw("<p>another page</p>");
    const picked = [...kept.querySelectorAll("option")].filter(
      (o) => o.selected,
    );
    expect(picked.map((o) => [o.value, o.text])).toEqual([
      ["2", "Two"],
      ["found", "Found by search"],
    ]);
  });

  it("leaves a single select holding its pick, or nothing new when none", async () => {
    await mount(
      select(
        "a",
        "",
        '<option value="">None</option><option value="1">One</option><option value="2">Two</option>',
      ) +
        select(
          "b",
          "",
          '<option value="">None</option><option value="1">One</option>',
        ),
    );
    const [a, b] = [$("a"), $("b")];
    a.tomselect.setValue("2");
    await redraw("<p>another page</p>");
    expect(a.value).toBe("2");
    expect(b.options).toHaveLength(2);
  });

  it("builds one working picker on a page restored with the markup of the last one", async () => {
    await mount(select("s"));
    const copy = document.body.innerHTML;
    await redraw("<p>another page</p>");
    await redraw(copy);
    expect(document.querySelectorAll(".ts-wrapper")).toHaveLength(1);
    expect($("s").tomselect).toBeDefined();
  });

  it("keeps the document's listeners the same over five visits to the page", async () => {
    const live = new Map();
    const add = vi.spyOn(document, "addEventListener");
    const remove = vi.spyOn(document, "removeEventListener");
    add.mockImplementation(function (type, fn, options) {
      live.set(fn, type);
      return EventTarget.prototype.addEventListener.call(
        this,
        type,
        fn,
        options,
      );
    });
    remove.mockImplementation(function (type, fn, options) {
      live.delete(fn);
      return EventTarget.prototype.removeEventListener.call(
        this,
        type,
        fn,
        options,
      );
    });
    const page = select("a") + select("b");
    await mount(page);
    const first = live.size;
    for (let visit = 0; visit < 5; visit++) {
      await redraw("<p>another page</p>");
      await redraw(page);
    }
    expect(live.size).toBe(first);
    add.mockRestore();
    remove.mockRestore();
  });
});

describe("a pick made right after typing", () => {
  const nameList = (id, name) =>
    select(
      id,
      'data-tom-select-preset-value="name-select"',
      `<option value="">Choose...</option><option value="1">${name}</option>`,
    );

  it("leaves the picker closed when the next field is chosen", async () => {
    await mount(nameList("a", "Sam Supervisor") + nameList("b", "Wood Shop"));
    vi.useFakeTimers();
    const [first, next] = [$("a").tomselect, $("b").tomselect];
    first.focus();
    vi.advanceTimersByTime(0); // the picker opens on focus
    first.control_input.value = "Sam";
    first.control_input.dispatchEvent(new Event("input"));
    first.dropdown_content.querySelector("[data-value='1']").click();
    next.focus();
    vi.runAllTimers();

    expect(first.getValue()).toBe("1");
    expect(first.isOpen).toBe(false);
    expect(document.activeElement).toBe(next.control_input);
  });
});

describe("team captain preset", () => {
  const picker = async (fetchMock) => {
    vi.stubGlobal("fetch", fetchMock);
    await mount(select("c", 'data-tom-select-preset-value="team-captain"', ""));
    vi.useFakeTimers();
    return $("c");
  };

  it.each(["a"])("does not search for %j", async (query) => {
    const fetchMock = answer({ users: [] });
    type(await picker(fetchMock), query);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("searches once two characters are typed, offering name and username", async () => {
    const fetchMock = answer({
      users: [{ id: 4, username: "ann", name: "Ann Lee" }],
    });
    const captain = await picker(fetchMock);
    type(captain, "ann");
    expect(fetchMock.mock.calls.map(([url]) => url)).toEqual([
      "/repositories/populate_users?search=ann",
    ]);
    await vi.waitFor(() =>
      expect(captain.tomselect.options["4"]).toMatchObject({
        id: 4,
        username: "Ann Lee (ann)",
      }),
    );
  });
});

describe("kit user preset", () => {
  const picker = async (fetchMock) => {
    vi.stubGlobal("fetch", fetchMock);
    await mount(select("k", 'data-tom-select-preset-value="kit-user"', ""));
    vi.useFakeTimers();
    return $("k");
  };

  it.each(["a"])("does not search for %j", async (query) => {
    const fetchMock = answer({ users: [] });
    type(await picker(fetchMock), query);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("searches once two characters are typed, offering each user's name", async () => {
    const fetchMock = answer({ users: [{ id: 4, name: "Ann Lee" }] });
    const kitUser = await picker(fetchMock);
    type(kitUser, "ann");
    expect(fetchMock.mock.calls.map(([url]) => url)).toEqual([
      "/project_kits/populate_kit_users?search=ann",
    ]);
    await vi.waitFor(() =>
      expect(kitUser.tomselect.options["4"]).toMatchObject({
        id: 4,
        name: "Ann Lee",
      }),
    );
  });
});

describe("user search preset", () => {
  const picker = async (fetchMock, extra = "") => {
    vi.stubGlobal("fetch", fetchMock);
    await mount(
      select("u", `data-tom-select-preset-value="user-search" ${extra}`, ""),
    );
    vi.useFakeTimers();
    return $("u");
  };

  it.each(["a"])("does not search for %j", async (query) => {
    const fetchMock = answer({ users: [] });
    type(await picker(fetchMock), query);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("searches once two characters are typed, offering users by username", async () => {
    const fetchMock = answer({ users: [{ username: "ann", name: "Ann Lee" }] });
    const users = await picker(fetchMock);
    type(users, "ann");
    expect(fetchMock.mock.calls.map(([url]) => url)).toEqual([
      "/users/search?search=ann",
    ]);
    await vi.waitFor(() =>
      expect(users.tomselect.options.ann).toMatchObject({
        id: "ann",
        name: "Ann Lee",
      }),
    );
  });

  it("shows each user with a link to their profile that opens in a new tab", () => {
    const { render } = tomSelectPreset(
      "user-search",
      document.createElement("select"),
    );
    const escape = () => "escaped twice";
    const item = render.item({ id: "ann", name: "Ann" }, escape);
    expect(item.outerHTML).toBe(
      '<a class="ts-item" href="/ann" target="_blank">Ann</a>',
    );
    const option = render.option({ id: "bo" }, escape);
    expect(option.querySelector("strong").innerText).toBe("bo");
    expect(option.querySelector("a").getAttribute("href")).toBe("/bo");
    expect(option.querySelector("a").innerText).toBe("@bo");
    const opened = new MouseEvent("click", { bubbles: true, cancelable: true });
    option
      .querySelector("a")
      .addEventListener("click", (e) => e.preventDefault());
    const stop = vi.spyOn(opened, "stopPropagation");
    option.querySelector("a").dispatchEvent(opened);
    expect(stop).toHaveBeenCalled();
  });

  it("shows a name with & and < as typed, not escaped twice", () => {
    const { render } = tomSelectPreset(
      "user-search",
      document.createElement("select"),
    );
    const escape = (text) => String(text).replaceAll("&", "&amp;");
    const user = { id: "ann", name: "Ann & <Bo>" };
    expect(render.item(user, escape).textContent).toBe("Ann & <Bo>");
    const option = render.option(user, escape);
    expect(option.querySelector("strong").textContent).toBe("Ann & <Bo>");
    expect(option.querySelector("strong").children).toHaveLength(0);
  });

  it("names a picked user without a name by their username", () => {
    const { render } = tomSelectPreset(
      "user-search",
      document.createElement("select"),
    );
    const item = render.item({ id: "ann", name: "" }, (text) => text);
    expect(item.outerHTML).toBe(
      '<a class="ts-item" href="/ann" target="_blank">ann</a>',
    );
  });

  it("removes picked users with a button when several can be picked", async () => {
    const users = await picker(answer({ users: [] }), "multiple");
    expect(Object.keys(users.tomselect.plugins.loaded)).toEqual([
      "remove_button",
    ]);
  });
});

describe("new staff preset", () => {
  it("shows each person by name with a link to their profile", () => {
    const { render, shouldLoad } = tomSelectPreset("new-staff");
    const escape = (text) => text;
    expect(render.item({ id: "ann", name: "Ann" }, escape)).toContain(
      '<a class="ms-1" href="/ann">Ann</a>',
    );
    expect(render.option({ id: "ann", name: "Ann" }, escape)).toContain(
      '<small class="text-muted ms-2">@ann</small>',
    );
    expect([shouldLoad("a"), shouldLoad("ab")]).toEqual([false, true]);
  });
});

describe("user-fastsearch controller", () => {
  const page = `
    <div data-controller="user-fastsearch" data-action="submit->user-fastsearch#copy">
      <select id="pick" data-user-fastsearch-target="picker"><option value="ann" selected>Ann</option></select>
      <form id="sign_in" onsubmit="return false">
        <input type="hidden" name="authenticity_token" value="t">
        <input type="hidden" name="username" id="sign_in_username">
      </form>
      <form id="view">
        <input type="hidden" name="username" id="view_username">
      </form>
      <form id="other"></form>
    </div>`;

  it("copies the picked username into the field of the form submitted", async () => {
    await mount(page);
    $("sign_in").dispatchEvent(new Event("submit", { bubbles: true }));
    expect($("sign_in_username").value).toBe("ann");
    expect($("view_username").value).toBe("");
  });

  it("leaves a form without a username field as it is", async () => {
    await mount(page);
    expect(() =>
      $("other").dispatchEvent(new Event("submit", { bubbles: true })),
    ).not.toThrow();
    expect([$("sign_in_username").value, $("view_username").value]).toEqual([
      "",
      "",
    ]);
  });
});

// Every server search answers the picker, also when the search fails, so its
// list never keeps waiting; each keeps its own minimum length.
describe.each([
  ["user-search", "/users/search", 2],
  ["new-staff", "/repositories/populate_users", 2],
  ["kit-user", "/project_kits/populate_kit_users", 2],
  ["team-captain", "/repositories/populate_users", 2],
  ["repository-user", "/repositories/populate_users", 2],
  ["volunteer-user", "/volunteers/populate_users", 2],
])("%s server search", (name, path, minLength) => {
  const preset = () => tomSelectPreset(name, document.createElement("select"));

  it(`searches from ${minLength} characters`, () => {
    const { shouldLoad } = preset();
    expect(shouldLoad("a".repeat(minLength - 1))).toBe(false);
    expect(shouldLoad("a".repeat(minLength))).toBe(true);
  });

  it("asks for the typed text, encoded", async () => {
    const fetchMock = answer({ users: [] });
    vi.stubGlobal("fetch", fetchMock);
    const callback = vi.fn();
    preset().load.call({ clearOptions() {} }, "a&b c", callback);
    await vi.waitFor(() => expect(callback).toHaveBeenCalledWith([]));
    expect(fetchMock.mock.calls[0][0]).toBe(`${path}?search=a%26b+c`);
  });

  it(`${name === "user-search" ? "drops" : "keeps"} the last results before showing new ones`, async () => {
    vi.stubGlobal("fetch", answer({ users: [] }));
    const callback = vi.fn();
    const clearOptions = vi.fn();
    preset().load.call({ clearOptions }, "ann", callback);
    await vi.waitFor(() => expect(callback).toHaveBeenCalledWith([]));
    expect(clearOptions).toHaveBeenCalledTimes(name === "user-search" ? 1 : 0);
  });

  it.each([
    ["the connection drops", () => Promise.reject(new TypeError("offline"))],
    ["the server refuses", async () => new Response("{}", { status: 500 })],
    ["the answer is not JSON", async () => new Response("<html></html>")],
  ])("answers with no options and says why when %s", async (_, fetchFn) => {
    vi.stubGlobal("fetch", vi.fn(fetchFn));
    const callback = vi.fn();
    preset().load.call({ clearOptions() {} }, "ann", callback);
    await vi.waitFor(() => expect(callback).toHaveBeenCalledWith());
    expect(toasts.map((t) => t.type)).toEqual(["error"]);
  });
});

describe("tom-select presets", () => {
  it("refuses a preset it does not know", () => {
    expect(() => tomSelectPreset("x")).toThrow('Unknown tom-select preset "x"');
    expect(() => tomSelectPreset("toString")).toThrow(
      'Unknown tom-select preset "toString"',
    );
  });

  it("searches a name list by name, showing every option", () => {
    expect(tomSelectPreset("name-select")).toEqual({
      searchField: ["name"],
      valueField: "id",
      labelField: "name",
      maxOptions: null,
      searchOnKeyUp: true,
    });
  });

  it("lets a tag be picked or typed, with its buttons", () => {
    expect(tomSelectPreset("tags")).toEqual({
      plugins: ["remove_button", "restore_on_backspace", "clear_button"],
      create: true,
      persist: false,
    });
  });
});

describe("volunteer user preset", () => {
  it("offers each volunteer by name, ten at a time", async () => {
    vi.stubGlobal(
      "fetch",
      answer({ users: [{ id: 4, name: "Ann", email: "a@example.com" }] }),
    );
    const preset = tomSelectPreset("volunteer-user");
    expect(preset).toMatchObject({
      searchField: ["name", "username"],
      valueField: "id",
      labelField: "name",
      options: [],
      maxOptions: 10,
      searchPlaceholder: "Choose User...",
      searchOnKeyUp: true,
    });
    const callback = vi.fn();
    preset.load("ann", callback);
    await vi.waitFor(() =>
      expect(callback).toHaveBeenCalledWith([{ id: 4, name: "Ann" }]),
    );
  });
});

// A staff member may type a username as well as a name: the server returns the users matching either,
// and the picker keeps them instead of filtering them out again by name.
describe.each([
  ["kit-user", { id: 4, name: "Ann Lee", username: "alee" }],
  ["volunteer-user", { id: 4, name: "Ann Lee", username: "alee" }],
  ["new-staff", { id: "alee", name: "Ann Lee", username: "alee" }],
])("%s preset keeps a hit found by username", (preset, user) => {
  it("lists the user for a username that is not part of the name", async () => {
    vi.stubGlobal("fetch", answer({ users: [user] }));
    await mount(select("u", `data-tom-select-preset-value="${preset}"`, ""));
    vi.useFakeTimers();
    type($("u"), "alee");
    await vi.waitFor(() =>
      expect(Object.keys($("u").tomselect.options)).toHaveLength(1),
    );
    expect($("u").tomselect.search("alee").items).toHaveLength(1);
  });
});

describe("locker presets", () => {
  const escape = (s) => String(s).replace(/</g, "&lt;");

  it.each(["option", "item"])(
    "shows the preferred locker %s with its number and size",
    (kind) => {
      const { render } = tomSelectPreset("preferred-locker");
      expect(render[kind]({ text: "12", size: "Large" }, escape)).toBe(
        "<div>Locker 12 - Size Large</div>",
      );
    },
  );

  it("marks a staff only locker", () => {
    const { render } = tomSelectPreset("preferred-locker");
    expect(
      render.option({ text: "3", size: "<S>", staffOnly: "true" }, escape),
    ).toBe("<div>Locker 3 - Size &lt;S> - Staff only</div>");
  });

  it("shows a locker size with its product details, escaped", () => {
    const { render } = tomSelectPreset("locker-variant");
    const html = render.option(
      {
        text: "Small",
        data: JSON.stringify({
          displayName: "Locker <S>",
          sku: "L-1",
          price: "10.00",
        }),
      },
      escape,
    );
    expect(html).toContain("Small");
    expect(html).toContain("Locker &lt;S>");
    expect(html).toContain("L-1");
    expect(html).toContain("10.00");
    expect(render.option({ text: "Bare" }, escape)).toContain("Bare");
  });

  it("keeps a disabled locker size select disabled", async () => {
    await mount(
      select("v", 'disabled data-tom-select-preset-value="locker-variant"'),
    );
    expect($("v").tomselect.isDisabled).toBe(true);
  });
});

describe("removeTomSelect", () => {
  it("leaves a select without a picker as it is", () => {
    document.body.innerHTML =
      '<select id="p"><option value="1">One</option></select>';
    expect(() => removeTomSelect($("p"))).not.toThrow();
    expect($("p").options).toHaveLength(1);
  });

  it("names a picked value it has no option for by the value itself", () => {
    document.body.innerHTML = '<select id="p" multiple></select>';
    const select = $("p");
    select.tomselect = {
      settings: { labelField: "text" },
      options: {},
      getValue: () => ["ann"],
      destroy: () => delete select.tomselect,
    };
    removeTomSelect(select);
    const [option] = select.querySelectorAll("option");
    expect([option.value, option.textContent, option.selected]).toEqual([
      "ann",
      "ann",
      true,
    ]);
  });
});
