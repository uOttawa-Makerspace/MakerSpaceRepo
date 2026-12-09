// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

// The "Notify failed" button on the staff printer updates page fills the failed-print popup with
// the printer and, when a session is in use, its user.
function fakeTomSelect() {
  return {
    options: [],
    value: "valueFromBefore",
    clearOptions: vi.fn(function () {
      this.options = [];
    }),
    clear: vi.fn(function () {
      this.value = "";
    }),
    addOption: vi.fn(function (option) {
      this.options.push(option);
    }),
    setValue: vi.fn(function (value) {
      this.value = value;
    }),
  };
}

async function loadPage({ withSelect = true } = {}) {
  document.body.innerHTML = `
    ${withSelect ? '<select id="print_failed_message_username"></select>' : ""}
    <select id="printerNumberSelect"><option value="7">7</option><option value="9">9</option></select>
    <textarea id="print_failed_message_staff_notes">old notes</textarea>
    <button class="print-failed-button" data-username="ada" data-printer-number="7">Notify failed</button>
    <button class="print-failed-button" data-username="" data-printer-number="9">Notify failed</button>`;
  const select = withSelect ? fakeTomSelect() : null;
  if (select)
    document.getElementById("print_failed_message_username").tomselect = select;
  vi.resetModules();
  await import("../../../app/javascript/entrypoints/staff_printers_updates.js");
  return { select, buttons: document.querySelectorAll(".print-failed-button") };
}

describe("staff printer updates: Notify failed popup", () => {
  beforeEach(() => {
    document.body.innerHTML = "";
  });

  it("fills in the user of the printer's in-use session and the printer, and clears the notes", async () => {
    const { select, buttons } = await loadPage();
    buttons[0].click();

    expect(select.options).toEqual([{ id: "ada", name: "ada" }]);
    expect(select.value).toBe("ada");
    expect(document.getElementById("printerNumberSelect").value).toBe("7");
    expect(
      document.getElementById("print_failed_message_staff_notes").value,
    ).toBe("");
  });

  it("leaves the user empty when the printer has no session in use", async () => {
    const { select, buttons } = await loadPage();
    buttons[1].click();

    expect(select.options).toEqual([]);
    expect(select.value).toBe("");
    expect(select.addOption).not.toHaveBeenCalled();
    expect(document.getElementById("printerNumberSelect").value).toBe("9");
  });

  it("still fills in the printer when the user picker is not on the page", async () => {
    const { buttons } = await loadPage({ withSelect: false });
    buttons[0].click();

    expect(document.getElementById("printerNumberSelect").value).toBe("7");
    expect(
      document.getElementById("print_failed_message_staff_notes").value,
    ).toBe("");
  });
});
