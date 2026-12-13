// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";

const { default: PrintFailed } =
  await import("../../../app/javascript/controllers/print_failed_controller.js");

const $ = (id) => document.getElementById(id);
let application;
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

// A stand-in for the picker the tom-select controller gives each select.
function picker(el) {
  const ts = {
    value: "",
    options: [],
    clearOptions: vi.fn(() => (ts.options = [])),
    clear: vi.fn(() => (ts.value = "")),
    addOption: vi.fn((o) => ts.options.push(o)),
    refreshOptions: vi.fn(),
    getValue: () => ts.value,
    setValue: vi.fn((v, silent) => {
      ts.value = v;
      el.value = v;
      if (!silent) el.dispatchEvent(new Event("change", { bubbles: true }));
    }),
  };
  el.tomselect = ts;
  return ts;
}

const page = `
  <section data-controller="print-failed">
    <button id="notify" data-action="print-failed#fill" data-username="bo" data-printer-number="7">Notify failed</button>
    <button id="notify-idle" data-action="print-failed#fill" data-username="" data-printer-number="5">Notify failed</button>
    <select id="user" data-print-failed-target="user"></select>
    <select id="printer" data-print-failed-target="printer" data-action="print-failed#fillLastUser">
      <option value=""></option><option value="5">P5</option><option value="7">P7</option>
    </select>
    <input id="notes" data-print-failed-target="notes" value="old notes">
  </section>`;

async function mount(fetchMock) {
  vi.stubGlobal("fetch", fetchMock);
  document.body.innerHTML = page;
  const pickers = { user: picker($("user")), printer: picker($("printer")) };
  application = Application.start();
  application.register("print-failed", PrintFailed);
  await flush();
  await flush();
  return pickers;
}

const lastUsers = (body) =>
  vi.fn().mockResolvedValue({ ok: true, json: async () => body });

afterEach(() => {
  application?.stop();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
  document.body.innerHTML = "";
});

// The print failed form of the printer usage log.
describe("print failed form", () => {
  it("asks for the last user of each printer once, as JSON", async () => {
    const fetchMock = lastUsers({});
    await mount(fetchMock);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(fetchMock).toHaveBeenCalledWith(
      "/printers/last_user_assigned_to_printer",
      { headers: { Accept: "application/json" } },
    );
  });

  it("fills the user from the last session of the chosen printer", async () => {
    const { user, printer } = await mount(
      lastUsers({ 5: { id: 1, username: "ann", name: "Ann" } }),
    );
    printer.setValue("5");
    expect(user.value).toBe("ann");
    expect(user.options).toEqual([{ id: "ann", name: "Ann" }]);
    expect(user.refreshOptions).toHaveBeenCalled();
  });

  it("keeps a user already picked", async () => {
    const { user, printer } = await mount(
      lastUsers({ 5: { id: 1, username: "ann", name: "Ann" } }),
    );
    user.value = "typed";
    printer.setValue("5");
    expect(user.value).toBe("typed");
  });

  it("leaves the user empty for a printer with no last session", async () => {
    const { user, printer } = await mount(lastUsers({ 5: {} }));
    printer.setValue("7");
    printer.setValue("5");
    expect(user.value).toBe("");
  });

  it("reports a failed response instead of parsing it", async () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    const json = vi.fn();
    await mount(vi.fn().mockResolvedValue({ ok: false, status: 500, json }));
    expect(json).not.toHaveBeenCalled();
    expect(error).toHaveBeenCalled();
  });

  it("reports a rejected lookup and leaves the prefill empty", async () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    const { user, printer } = await mount(
      vi.fn().mockRejectedValue(new Error("offline")),
    );
    expect(error).toHaveBeenCalled();
    printer.setValue("5");
    expect(user.value).toBe("");
  });

  it("fills the form with the user and printer of a Notify failed button", async () => {
    const { user, printer } = await mount(
      lastUsers({ 7: { username: "zed", name: "Zed" } }),
    );
    user.addOption({ id: "earlier", name: "Earlier" });
    $("notify").click();
    expect(user.clearOptions).toHaveBeenCalled();
    expect(user.options).toEqual([{ id: "bo", name: "bo" }]);
    expect(user.value).toBe("bo");
    expect(printer.setValue).toHaveBeenCalledWith("7", true);
    expect($("notes").value).toBe("");
  });

  it("leaves the user empty for a Notify failed button of a printer not in use", async () => {
    const { user, printer } = await mount(
      lastUsers({ 5: { username: "ann", name: "Ann" } }),
    );
    user.addOption({ id: "earlier", name: "Earlier" });
    user.value = "earlier";
    $("notify-idle").click();
    expect(user.options).toEqual([]);
    expect(user.value).toBe("");
    expect(user.addOption).toHaveBeenCalledTimes(1);
    expect(printer.value).toBe("5");
    expect($("notes").value).toBe("");
  });
});
