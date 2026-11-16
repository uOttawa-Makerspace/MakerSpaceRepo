// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";
import AssignStaffDialog from "../../../app/javascript/controllers/assign_staff_dialog_controller.js";

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
});

async function mount() {
  document.body.innerHTML = `
    <button id="row-1" data-assign-staff-url="/job_orders/1/assign_staff"></button>
    <button id="row-2" data-assign-staff-url="/job_orders/2/assign_staff"></button>
    <button id="plain"></button>
    <div id="dialog" class="modal" data-controller="assign-staff-dialog">
      <form action="/job_orders" data-assign-staff-dialog-target="form">
        <select data-assign-staff-dialog-target="select">
          <option value="">Select staff...</option>
          <option value="7">Staffer</option>
        </select>
        <input type="submit" value="Assign" disabled data-assign-staff-dialog-target="submit">
      </form>
    </div>`;
  application = Application.start();
  application.register("assign-staff-dialog", AssignStaffDialog);
  await settle();
  const dialog = document.getElementById("dialog");
  return {
    dialog,
    form: dialog.querySelector("form"),
    submit: dialog.querySelector("[type=submit]"),
    select: dialog.querySelector("select"),
  };
}

// Bootstrap fires show.bs.modal on the dialog, naming the button that opened it.
function openFrom(dialog, buttonId) {
  const event = new Event("show.bs.modal");
  Object.defineProperty(event, "relatedTarget", {
    value: buttonId ? document.getElementById(buttonId) : null,
  });
  dialog.dispatchEvent(event);
}

const formPath = (form) => new URL(form.action, "http://x").pathname;

describe("assign-staff dialog", () => {
  it("assigns to the order of the row button that opened it", async () => {
    const { dialog, form, submit } = await mount();
    expect(submit.disabled).toBe(true);
    openFrom(dialog, "row-2");
    expect(submit.disabled).toBe(false);
    expect(formPath(form)).toBe("/job_orders/2/assign_staff");
    openFrom(dialog, "row-1");
    expect(formPath(form)).toBe("/job_orders/1/assign_staff");
  });

  it("clears the staff picked for the previous order", async () => {
    const { dialog, select } = await mount();
    select.value = "7";
    openFrom(dialog, "row-1");
    expect(select.value).toBe("");
  });

  it("clears the staff picker built over the select", async () => {
    const { dialog, select } = await mount();
    const clear = vi.fn();
    select.tomselect = { clear };
    openFrom(dialog, "row-1");
    expect(clear).toHaveBeenCalledTimes(1);
  });

  it("leaves the form as it is when opened without a row button", async () => {
    const { dialog, form, select, submit } = await mount();
    select.value = "7";
    openFrom(dialog, null);
    openFrom(dialog, "plain");
    expect(formPath(form)).toBe("/job_orders");
    expect(select.value).toBe("7");
    expect(submit.disabled).toBe(true);
  });

  it("stops listening to the dialog once disconnected", async () => {
    const { dialog, form } = await mount();
    dialog.removeAttribute("data-controller");
    await settle();
    openFrom(dialog, "row-1");
    expect(formPath(form)).toBe("/job_orders");
  });
});
