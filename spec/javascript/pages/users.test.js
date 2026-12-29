// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

const selects = [];
vi.mock("tom-select", () => ({
  default: class {
    constructor(el, config) {
      this.el = el;
      this.config = config;
      this.cleared = 0;
      this.optionsCleared = 0;
      this.synced = 0;
      el.tomselect = this;
      selects.push(this);
    }
    clear() {
      this.cleared++;
    }
    clearOptions() {
      this.optionsCleared++;
    }
    sync() {
      this.synced++;
    }
  },
}));
const toasts = vi.hoisted(() => []);
vi.mock("../../../app/javascript/src/toast", () => ({
  showToast: (message, options) => toasts.push({ message, ...options }),
}));
vi.mock("../../../app/javascript/src/csrf", () => ({
  csrfHeaders: (headers) => ({ ...headers, "X-CSRF-Token": "tok" }),
}));

await import("../../../app/javascript/entrypoints/users.js");

const $ = (id) => document.getElementById(id);
const load = (html, hash = "") => {
  window.happyDOM.setURL(`http://localhost/users/ann${hash}`);
  document.body.innerHTML = html;
  selects.length = 0;
  document.dispatchEvent(new Event("turbo:load"));
};

// the page script reads these on every load
const BASE = '<div id="staff-space-changer"></div>';

beforeEach(() => {
  vi.spyOn(console, "log").mockImplementation(() => {});
});

describe("profile tabs", () => {
  const tabs = (admin) => `
    <ul id="myTab">
      <a class="nav-link" id="t-info" href="#info"></a>
      <a class="nav-link" id="t-badges" href="#badges"></a>
      ${admin ? '<a class="nav-link" id="admin-tab" href="#admin"></a>' : ""}
    </ul>
    ${admin ? '<div id="adminTabPane"><a class="nav-link" id="a-roles" href="#admin-roles"></a><a class="nav-link" id="a-keys" href="#admin-keys"></a></div>' : ""}
    ${BASE}`;

  it("opens the tab named by the address", () => {
    const clicked = [];
    document.addEventListener("click", (e) => clicked.push(e.target.id), {
      capture: true,
    });
    load(tabs(false), "#badges");
    expect(clicked).toContain("t-badges");
    expect(clicked).not.toContain("t-info");
  });

  it("puts the tab in the address when it is clicked", () => {
    load(tabs(false));
    $("t-badges").click();
    expect(window.location.hash).toBe("#badges");
  });

  it("opens the admin tab and keeps the admin sub tab for an admin address", () => {
    const clicked = [];
    document.addEventListener("click", (e) => clicked.push(e.target.id), {
      capture: true,
    });
    load(tabs(true), "#admin-keys");
    expect(clicked).toContain("a-keys");
    expect(clicked).toContain("admin-tab");
    expect(window.location.hash).toBe("#admin-keys");
  });

  it("puts an admin sub tab in the address when it is clicked", () => {
    load(tabs(true));
    $("a-roles").click();
    expect(window.location.hash).toBe("#admin-roles");
  });

  it("ignores an admin address for someone without the admin tab", () => {
    load(tabs(false), "#admin-keys");
    expect(window.location.hash).toBe("#admin-keys");
  });

  it("puts the address back after a form submit reloads the page", () => {
    window.happyDOM.setURL("http://localhost/users/ann#badges");
    document.dispatchEvent(new Event("turbo:submit-start"));
    load(BASE);
    expect(window.location.hash).toBe("#badges");
  });

  it("puts the address back only once after a form submit", () => {
    window.happyDOM.setURL("http://localhost/users/ann#badges");
    document.dispatchEvent(new Event("turbo:submit-start"));
    load(BASE);
    load(BASE, "#info");
    expect(window.location.hash).toBe("#info");
  });

  it("opens the tab of the address kept from a form submit", () => {
    window.happyDOM.setURL("http://localhost/users/ann#badges");
    document.dispatchEvent(new Event("turbo:submit-start"));
    const clicked = [];
    document.addEventListener("click", (e) => clicked.push(e.target.id), {
      capture: true,
    });
    load(tabs(false));
    expect(clicked).toContain("t-badges");
  });

  it("opens no tab when the address names none", () => {
    const clicked = [];
    document.addEventListener("click", (e) => clicked.push(e.target.id), {
      capture: true,
    });
    load(tabs(true));
    expect(clicked).toEqual([]);
    expect(window.location.hash).toBe("");
  });

  it("opens the admin tab once on an admin address", () => {
    const clicked = [];
    document.addEventListener("click", (e) => clicked.push(e.target.id), {
      capture: true,
    });
    load(tabs(true), "#admin-roles");
    expect(clicked).toEqual(["a-roles", "admin-tab"]);
    expect(window.location.hash).toBe("#admin-roles");
  });

  it("sets up the rest of the page when the admin tab has no admin pane", () => {
    load(`<ul id="myTab"><a class="nav-link" id="admin-tab" href="#admin"></a></ul>
      <button class="role-button" id="r" value="staff"></button>${BASE}`);
    $("r").click();
    expect($("staff-space-changer").style.display).toBe("block");
  });

  it("adds no history entry for a click on the tab already in the address", () => {
    load(tabs(false), "#badges");
    const before = window.history.length;
    $("t-badges").click();
    expect(window.history.length).toBe(before);
    $("t-info").click();
    expect(window.history.length).toBe(before + 1);
    expect(window.location.hash).toBe("#info");
  });

  it("opens an admin sub tab named by the address only inside the admin pane", () => {
    const clicked = [];
    document.addEventListener("click", (e) => clicked.push(e.target.id), {
      capture: true,
    });
    load(
      `${tabs(true)}<a class="nav-link" id="stray" href="#admin-keys"></a>`,
      "#admin-keys",
    );
    expect(clicked).toEqual(["a-keys", "admin-tab"]);
  });

  it("opens the outer admin tab itself for its own address", () => {
    const clicked = [];
    document.addEventListener("click", (e) => clicked.push(e.target.id), {
      capture: true,
    });
    load(tabs(true), "#admin");
    expect(clicked).toEqual(["admin-tab"]);
  });
});

describe("show and hide controls", () => {
  it("shows and enables its target when a show control is checked", () => {
    load(
      `${BASE}<input type="radio" id="r" data-show="#extra"><div id="extra" style="display:none"></div>`,
    );
    $("r").checked = true;
    $("r").dispatchEvent(new Event("change"));
    expect($("extra").style.display).toBe("block");
    expect($("extra").disabled).toBe(false);
  });

  it("hides and disables its target when a hide control is checked", () => {
    load(
      `${BASE}<input type="radio" id="r" data-hide="#extra"><input id="extra">`,
    );
    $("r").checked = true;
    $("r").dispatchEvent(new Event("change"));
    expect($("extra").style.display).toBe("none");
    expect($("extra").disabled).toBe(true);
  });

  it("applies an already checked control at once", () => {
    load(
      `${BASE}<input type="radio" id="r" data-hide="#extra" checked><input id="extra">`,
    );
    expect($("extra").style.display).toBe("none");
  });

  it("shows its target when a control has both a show and a hide target", () => {
    load(
      `${BASE}<input type="radio" id="r" data-show="#extra" data-hide="#other"><div id="extra" style="display:none"></div><div id="other"></div>`,
    );
    $("r").checked = true;
    $("r").dispatchEvent(new Event("change"));
    expect($("extra").style.display).toBe("block");
    expect($("other").style.display).toBe("");
  });

  it("applies every control in page order", () => {
    load(
      `${BASE}<input type="radio" id="a" data-show="#extra" checked><input type="radio" id="b" data-hide="#extra" checked><input id="extra">`,
    );
    expect($("extra").style.display).toBe("none");
    expect($("extra").disabled).toBe(true);
  });

  it("reports no error for a control whose target is not on the page", () => {
    const errors = [];
    const record = (e) => errors.push(e.error ?? e);
    window.addEventListener("error", record);
    load(
      `${BASE}<input type="radio" id="r" data-hide="#gone" checked><input type="radio" id="s" data-hide="#extra" checked><input id="extra">`,
    );
    window.removeEventListener("error", record);
    expect(errors).toEqual([]);
    expect($("extra").style.display).toBe("none");
  });

  it("uses the hide target to show when the show attribute is empty", () => {
    load(
      `${BASE}<input type="radio" id="r" data-show="" data-hide="#extra" checked><div id="extra" style="display:none"></div>`,
    );
    expect($("extra").style.display).toBe("block");
    expect($("extra").disabled).toBe(false);
  });

  it("does nothing while unchecked", () => {
    load(
      `${BASE}<input type="radio" id="r" data-hide="#extra"><input id="extra">`,
    );
    $("r").dispatchEvent(new Event("change"));
    expect($("extra").style.display).toBe("");
  });
});

describe("program select", () => {
  // The program-picker controller (on the form's student fieldset) builds the
  // program picker and narrows it to the chosen faculty.
  it("builds no picker of its own for the program select", () => {
    load(`${BASE}
      <select id="user_faculty"><option value="Eng">Eng</option></select>
      <select id="user_program"><optgroup label="Eng"><option>Civil</option></optgroup></select>`);
    expect(selects).toHaveLength(0);
  });
});

describe("role buttons", () => {
  it("hides the space changer for a regular user and shows it otherwise", () => {
    load(`<button class="role-button" id="a" value="regular_user"></button>
      <button class="role-button" id="b" value="staff"></button>${BASE}`);
    $("a").click();
    expect($("staff-space-changer").style.display).toBe("none");
    $("b").click();
    expect($("staff-space-changer").style.display).toBe("block");
  });
});

describe("role buttons without the space changer", () => {
  it("reports no error when a role button is clicked", () => {
    const errors = [];
    const record = (e) => errors.push(e.error ?? e);
    window.addEventListener("error", record);
    load(`<button class="role-button" id="a" value="staff"></button>`);
    $("a").click();
    window.removeEventListener("error", record);
    expect(errors).toEqual([]);
  });
});

describe("key certificate upload", () => {
  const page = `${BASE}
    <form id="cert_form" action="/users/ann/cert"></form>
    <input type="file" class="key-cert-file" id="cert">
    <span id="cert_show"></span><span id="cert_hide" style="display:none"></span>`;

  const choose = (file) => {
    Object.defineProperty($("cert"), "files", {
      value: [file],
      configurable: true,
    });
    $("cert").dispatchEvent(new Event("change"));
  };
  const pdf = new File(["x"], "a.pdf", { type: "application/pdf" });

  it("uploads a PDF and swaps the prompt for the confirmation", async () => {
    load(page);
    const fetchMock = vi.fn(async () => ({ ok: true, text: async () => "{}" }));
    vi.stubGlobal("fetch", fetchMock);
    choose(pdf);
    await vi.waitFor(() => expect($("cert_show").style.display).toBe("none"));

    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("/users/ann/cert");
    expect(init.method).toBe("PATCH");
    expect(init.headers["X-CSRF-Token"]).toBe("tok");
    expect(init.body.get("cert").name).toBe("a.pdf");
    expect($("cert_hide").style.display).toBe("block");
  });

  it("keeps the prompt when the upload is refused", async () => {
    load(page);
    vi.stubGlobal("fetch", async () => ({ ok: false, text: async () => "" }));
    choose(pdf);
    await new Promise((r) => setTimeout(r, 0));
    expect($("cert_show").style.display).toBe("");
  });

  it("asks for a PDF when another kind of file is chosen", () => {
    load(page);
    const alertMock = vi.fn();
    vi.stubGlobal("alert", alertMock);
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    choose({ name: "a.png", type: "image/png" });
    expect(alertMock).toHaveBeenCalledWith("Please attach a pdf file only");
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("asks for a PDF when the file choice is emptied", () => {
    load(page);
    const alertMock = vi.fn();
    vi.stubGlobal("alert", alertMock);
    Object.defineProperty($("cert"), "files", {
      value: [],
      configurable: true,
    });
    $("cert").dispatchEvent(new Event("change"));
    expect(alertMock).toHaveBeenCalledWith("Please attach a pdf file only");
  });

  it("tells the user when the upload cannot be sent", async () => {
    load(page);
    document.documentElement.dataset.requestNetwork = "Server unreachable";
    toasts.length = 0;
    vi.stubGlobal("fetch", () => Promise.reject(new Error("offline")));
    choose(pdf);
    await vi.waitFor(() =>
      expect(toasts).toEqual([
        { message: "Server unreachable", type: "error" },
      ]),
    );
  });
});

describe("role spaces", () => {
  it("leaves a role space select as it is, as no page has one", () => {
    load(`${BASE}<select class="role-space-select"></select>`);
    expect(selects).toHaveLength(0);
  });

  it("counts only the space boxes beside the changed one", () => {
    load(`${BASE}<div>
      <input type="checkbox" class="set-user-space-button" id="s1" data-user-id="9" data-space-id="1">
    </div><div>
      <input type="checkbox" class="set-user-space-button" id="s2" data-user-id="8" data-space-id="2" checked>
    </div>`);
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    $("s1").dispatchEvent(new Event("change"));
    expect(JSON.parse(fetchMock.mock.calls[0][1].body)).toEqual({
      user_ids: ["9"],
      spaces: { 9: [] },
    });
    expect(fetchMock.mock.calls[0][1].headers).toEqual({
      Accept: "application/json",
      "Content-Type": "application/json",
      "X-CSRF-Token": "tok",
    });
  });

  it("sends the change even when no space is left checked", () => {
    load(`${BASE}<div>
      <input type="checkbox" class="set-user-space-button" id="s1" data-user-id="9" data-space-id="1" checked>
    </div>`);
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    $("s1").checked = false;
    $("s1").dispatchEvent(new Event("change"));
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(fetchMock.mock.calls[0][1].body).toBe(
      '{"user_ids":["9"],"spaces":{"9":[]}}',
    );
  });

  it("saves the checked spaces of a user as they change", () => {
    load(`${BASE}<div>
      <input type="checkbox" class="set-user-space-button" id="s1" data-user-id="9" data-space-id="1" checked>
      <input type="checkbox" class="set-user-space-button" id="s2" data-user-id="9" data-space-id="2">
      <input type="checkbox" class="set-user-space-button" id="s3" data-user-id="9" data-space-id="3" checked>
    </div>`);
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    $("s2").checked = true;
    $("s2").dispatchEvent(new Event("change"));

    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("/admin/users/set_role/");
    expect(init.method).toBe("PATCH");
    expect(JSON.parse(init.body)).toEqual({
      user_ids: ["9"],
      spaces: { 9: ["1", "2", "3"] },
    });
  });

  describe("when a save is answered", () => {
    const row = `${BASE}<div>
      <input type="checkbox" class="set-user-space-button" id="s1" data-user-id="9" data-space-id="1" checked>
      <input type="checkbox" class="set-user-space-button" id="s2" data-user-id="9" data-space-id="2">
      <input type="checkbox" class="set-user-space-button" id="s3" data-user-id="9" data-space-id="3">
    </div>`;
    const saved = () => ({ ok: true, text: () => Promise.resolve("") });
    const refused = () => ({
      ok: false,
      text: () => Promise.resolve('{"error":"Spaces were not changed"}'),
    });
    const ticked = () => ["s1", "s2", "s3"].filter((id) => $(id).checked);
    const settle = () => new Promise((resolve) => setTimeout(resolve));

    // fetch answers only when the example says so
    let answers;
    let fetchMock;
    beforeEach(() => {
      load(row);
      toasts.length = 0;
      answers = [];
      fetchMock = vi.fn(
        () =>
          new Promise((resolve, reject) => answers.push({ resolve, reject })),
      );
      vi.stubGlobal("fetch", fetchMock);
    });
    const answer = async (index, response) => {
      answers[index].resolve(response);
      await settle();
    };

    it("keeps the box as clicked when the change is saved", async () => {
      $("s2").click();
      await answer(0, saved());
      expect(ticked()).toEqual(["s1", "s2"]);
      expect(toasts).toEqual([]);
    });

    it("shows the reason and unticks the box when the change is refused", async () => {
      $("s2").click();
      await answer(0, refused());
      expect(ticked()).toEqual(["s1"]);
      expect(toasts).toEqual([
        { message: "Spaces were not changed", type: "error" },
      ]);
    });

    it("ticks the box again when the connection drops on an untick", async () => {
      document.documentElement.dataset.requestNetwork = "Server unreachable";
      $("s1").click();
      answers[0].reject(new Error("offline"));
      await settle();
      expect(ticked()).toEqual(["s1"]);
      expect(toasts).toEqual([
        { message: "Server unreachable", type: "error" },
      ]);
    });

    it("sends a second click only after the first is answered", async () => {
      $("s2").click();
      $("s3").click();
      expect(fetchMock).toHaveBeenCalledTimes(1);
      await answer(0, saved());
      expect(fetchMock).toHaveBeenCalledTimes(2);
      expect(JSON.parse(fetchMock.mock.calls[1][1].body).spaces).toEqual({
        9: ["1", "2", "3"],
      });
    });

    it("leaves both boxes ticked when the first save fails and the second is kept", async () => {
      $("s2").click();
      $("s3").click();
      await answer(0, refused());
      expect(ticked()).toEqual(["s1", "s2", "s3"]);
      await answer(1, saved());
      expect(ticked()).toEqual(["s1", "s2", "s3"]);
    });

    it("goes back to the first save when the second is refused", async () => {
      $("s2").click();
      $("s3").click();
      await answer(0, saved());
      await answer(1, refused());
      expect(ticked()).toEqual(["s1", "s2"]);
    });

    it("goes back to the stored boxes when both saves fail", async () => {
      $("s2").click();
      $("s3").click();
      await answer(0, refused());
      await answer(1, refused());
      expect(ticked()).toEqual(["s1"]);
    });

    it("sends a click made after the last answer at once", async () => {
      $("s2").click();
      await answer(0, saved());
      $("s3").click();
      expect(fetchMock).toHaveBeenCalledTimes(2);
    });
  });
});
