// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

const cookies = {};
vi.mock("js-cookie", () => ({
  default: {
    get: (name) => cookies[name],
    set: vi.fn((name, value) => (cookies[name] = value)),
  },
}));
const visits = vi.fn();
const toasts = [];
vi.mock("../../../app/javascript/src/toast", () => ({
  showToast: (message) => toasts.push(message),
}));
vi.mock("@hotwired/turbo-rails", () => ({ Turbo: { visit: visits } }));

const { default: Cookies } = await import("js-cookie");
const { toggleTheme } = await import("../../../app/javascript/src/theme.js");
await import("../../../app/javascript/src/forms.js");
await import("../../../app/javascript/src/accordion-load.js");
await import("../../../app/javascript/src/header.js");
await import("../../../app/javascript/src/report_spinner.js");

const load = () => document.dispatchEvent(new Event("turbo:load"));
const $ = (id) => document.getElementById(id);

beforeEach(() => {
  document.body.innerHTML = "";
  localStorage.clear();
  for (const key of Object.keys(cookies)) delete cookies[key];
  document.documentElement.removeAttribute("data-bs-theme");
});

describe("theme", () => {
  it("defaults to dark when no theme is saved", () => {
    load();
    expect(document.documentElement.dataset.bsTheme).toBe("dark");
  });

  it("applies the saved theme on load and toggles it with the button", () => {
    cookies.theme = "light";
    document.body.innerHTML = '<a id="themeToggler" href="#"></a>';
    load();
    expect(document.documentElement.dataset.bsTheme).toBe("light");

    const click = new Event("click", { cancelable: true });
    $("themeToggler").dispatchEvent(click);
    expect(click.defaultPrevented).toBe(true);
    expect(document.documentElement.dataset.bsTheme).toBe("dark");
    expect(Cookies.set).toHaveBeenCalledWith("theme", "dark", {
      expires: 365,
      sameSite: "lax",
      path: "/",
    });
  });

  it("toggles back and is available to inline handlers", () => {
    document.documentElement.dataset.bsTheme = "dark";
    window.toggleTheme();
    expect(document.documentElement.dataset.bsTheme).toBe("light");
    toggleTheme();
    expect(document.documentElement.dataset.bsTheme).toBe("dark");
  });

  it("starts from the system preference when the page has no theme yet", () => {
    window.matchMedia = () => ({ matches: false });
    toggleTheme();
    expect(document.documentElement.dataset.bsTheme).toBe("dark");
  });

  it("starts from a dark system preference when the page has no theme yet", () => {
    window.matchMedia = () => ({ matches: true });
    toggleTheme();
    expect(document.documentElement.dataset.bsTheme).toBe("light");
  });

  it("gives the page about to be shown the dark theme when none is saved", () => {
    const html = document.createElement("html");
    const body = document.createElement("body");
    html.append(body);
    const event = new Event("turbo:before-render");
    event.detail = { newBody: body };
    document.dispatchEvent(event);
    expect(html.dataset.bsTheme).toBe("dark");
  });

  it("sets the theme on the page about to be shown by Turbo", () => {
    cookies.theme = "light";
    const html = document.createElement("html");
    const body = document.createElement("body");
    html.append(body);
    const event = new Event("turbo:before-render");
    event.detail = { newBody: body };
    document.dispatchEvent(event);
    expect(html.dataset.bsTheme).toBe("light");

    const none = new Event("turbo:before-render");
    none.detail = {};
    document.dispatchEvent(none);
  });
});

describe("form helpers", () => {
  const field = (attrs) => `<input type="checkbox" id="c" ${attrs}>`;

  it("data-show reveals its targets while checked", () => {
    document.body.innerHTML = `${field('data-show=".t"')}<div class="t"></div>`;
    load();
    expect(document.querySelector(".t").hidden).toBe(true);
    $("c").checked = true;
    $("c").dispatchEvent(new Event("change"));
    expect(document.querySelector(".t").hidden).toBe(false);
  });

  it("data-hide hides its targets while checked", () => {
    document.body.innerHTML = `${field('data-hide=".t"')}<div class="t"></div>`;
    load();
    expect(document.querySelector(".t").hidden).toBe(false);
    $("c").checked = true;
    $("c").dispatchEvent(new Event("change"));
    expect(document.querySelector(".t").hidden).toBe(true);
  });

  const radios = (...rules) =>
    rules
      .map(
        ([id, rule, picked]) =>
          `<input type="radio" name="g" id="${id}" ${rule} ${picked ? "checked" : ""}>`,
      )
      .join("");
  const hidden = (selector) => document.querySelector(selector).hidden;
  const pick = (id) => {
    $(id).checked = true;
    $(id).dispatchEvent(new Event("change"));
  };

  it("lets the picked radio decide over the unpicked ones of its group", () => {
    document.body.innerHTML = `<form>${radios(
      ["a", 'data-show=".t"'],
      ["b", 'data-hide=".t"', true],
      ["c", 'data-hide=".t"'],
    )}</form><div class="t"></div>`;
    load();
    expect(hidden(".t")).toBe(true);
    pick("a");
    expect(hidden(".t")).toBe(false);
    pick("c");
    expect(hidden(".t")).toBe(true);
  });

  it("lets an unpicked radio hide the part that only it shows", () => {
    document.body.innerHTML = `<form>${radios(
      ["a", 'data-show=".t"', true],
      ["b", 'data-show=".u"'],
    )}</form><div class="t"></div><div class="u"></div>`;
    load();
    expect(hidden(".t")).toBe(false);
    expect(hidden(".u")).toBe(true);
    pick("b");
    expect(hidden(".u")).toBe(false);
  });

  it("reads a group with nothing picked radio by radio", () => {
    document.body.innerHTML = `${radios(
      ["a", 'data-show=".t"'],
      ["b", 'data-hide=".t"'],
    )}<div class="t"></div>`;
    load();
    expect(hidden(".t")).toBe(false);
  });

  // A browser that restores a form sets the picked radio without a change event.
  it("enables what the radio already picked at load enables, and disables what it disables", () => {
    document.body.innerHTML = `${radios(
      ["a", 'data-enable-on-select="#x" data-disable-on-select="#y"'],
      ["b", 'data-enable-on-select="#y" data-disable-on-select="#x"', true],
    )}<fieldset id="x"></fieldset><fieldset id="y" disabled></fieldset>`;
    load();
    expect($("x").disabled).toBe(true);
    expect($("y").disabled).toBe(false);
  });

  it("data-disable-on-select disables its targets while checked", () => {
    document.body.innerHTML = `${field('data-disable-on-select="#x"')}<input id="x">`;
    load();
    $("c").checked = true;
    $("c").dispatchEvent(new Event("change"));
    expect($("x").disabled).toBe(true);
    $("c").checked = false;
    $("c").dispatchEvent(new Event("change"));
    expect($("x").disabled).toBe(false);
  });

  it("data-enable-on-select enables its targets while checked", () => {
    document.body.innerHTML = `${field('data-enable-on-select="#x"')}<input id="x" disabled>`;
    load();
    $("c").checked = true;
    $("c").dispatchEvent(new Event("change"));
    expect($("x").disabled).toBe(false);
    $("c").checked = false;
    $("c").dispatchEvent(new Event("change"));
    expect($("x").disabled).toBe(true);
  });
});

describe("accordion state", () => {
  const page = `<div id="a" class="collapse"></div><div id="b" class="collapse show"></div><div id="d" class="collapse"></div>`;
  const key = () => window.location.pathname;
  const saved = () => JSON.parse(localStorage.getItem(key()));

  it("restores which sections were open or closed", () => {
    localStorage.setItem(
      key(),
      JSON.stringify({ a: true, b: false, gone: true, d: "x" }),
    );
    document.body.innerHTML = page;
    load();
    expect($("a").classList.contains("show")).toBe(true);
    expect($("b").classList.contains("show")).toBe(false);
    expect($("d").classList.contains("show")).toBe(false);
  });

  it("copes with unreadable saved state", () => {
    localStorage.setItem(key(), "{not json");
    document.body.innerHTML = page;
    expect(load).not.toThrow();
  });

  it("remembers a section as it opens and closes", () => {
    document.body.innerHTML = page;
    load();
    $("a").dispatchEvent(new Event("show.bs.collapse"));
    $("b").dispatchEvent(new Event("hide.bs.collapse"));
    expect(saved()).toEqual({ a: true, b: false });
  });

  it("starts again from unreadable saved state when one is changed", () => {
    document.body.innerHTML = page;
    load();
    localStorage.setItem(key(), "{bad");
    $("a").dispatchEvent(new Event("show.bs.collapse"));
    expect(saved()).toEqual({ a: true });
    localStorage.setItem(key(), "{bad");
    $("b").dispatchEvent(new Event("hide.bs.collapse"));
    expect(saved()).toEqual({ b: false });
  });
});

describe("header login modal and quick access", () => {
  it("focuses the username field when the login modal opens", () => {
    document.body.innerHTML = `<div id="site-header"></div>
      <div id="loginModal"><input id="login_modal_username_email"></div>`;
    load();
    $("loginModal").dispatchEvent(new Event("shown.bs.modal"));
    expect(document.activeElement).toBe($("login_modal_username_email"));
  });

  it("saves the page as a quick access link and reloads it", async () => {
    window.happyDOM.setURL("http://localhost/spaces/3");
    document.head.innerHTML = '<meta name="csrf-token" content="tok">';
    document.title = "My Space | MakerRepo";
    document.body.innerHTML = `<div id="site-header"></div><button id="add-new-quick-access"></button>`;
    const fetchMock = vi.fn(async () => ({
      ok: true,
      text: async () => "",
    }));
    vi.stubGlobal("fetch", fetchMock);
    load();
    $("add-new-quick-access").click();
    await vi.waitFor(() => expect(visits).toHaveBeenCalled());

    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("/quick_access_links/create");
    expect(init.method).toBe("POST");
    expect(init.headers["X-CSRF-Token"]).toBe("tok");
    expect(JSON.parse(init.body)).toEqual({
      name: "My Space",
      path: "/spaces/3",
    });
    expect(visits).toHaveBeenCalledWith("http://localhost/spaces/3");
  });

  it("saves and reloads the page the button names, not the address bar's", async () => {
    window.happyDOM.setURL("http://localhost/admin/job_types");
    document.head.innerHTML = '<meta name="csrf-token" content="tok">';
    document.title = "New Job Type | MakerRepo";
    document.body.innerHTML = `<div id="site-header"></div>
      <button id="add-new-quick-access" data-path="/admin/job_types/new"></button>`;
    const fetchMock = vi.fn(async () => ({
      ok: true,
      text: async () => "",
    }));
    vi.stubGlobal("fetch", fetchMock);
    load();
    $("add-new-quick-access").click();
    await vi.waitFor(() => expect(visits).toHaveBeenCalled());

    expect(JSON.parse(fetchMock.mock.calls[0][1].body).path).toBe(
      "/admin/job_types/new",
    );
    expect(visits).toHaveBeenCalledWith("/admin/job_types/new");
  });

  it("says why and stays on the page when the pin fails", async () => {
    visits.mockClear();
    document.body.innerHTML = `<div id="site-header"></div><button id="add-new-quick-access"></button>`;
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => ({
        ok: false,
        text: async () => '{"error":"Not saved"}',
      })),
    );
    load();
    $("add-new-quick-access").click();
    await vi.waitFor(() => expect(toasts).toEqual(["Not saved"]));
    expect(visits).not.toHaveBeenCalled();
  });
});

describe("report spinner", () => {
  it("shows the spinner once the report form is submitted", () => {
    document.body.innerHTML = `<form><button class="repository_report"></button></form>
      <span class="spinner" style="display:none"></span>`;
    load();
    expect(document.querySelector(".spinner").style.display).toBe("none");
    document
      .querySelector("form")
      .dispatchEvent(new Event("turbo:submit-start"));
    expect(document.querySelector(".spinner").style.display).toBe(
      "inline-block",
    );
  });
});
