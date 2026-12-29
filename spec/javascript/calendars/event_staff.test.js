// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";
import { EventStaff } from "../../../app/javascript/src/event_staff.js";

// The staff field of one opening of the event dialog, with the real TomSelect.

const listed = [
  { id: 1, name: "Ada", color: "#ff0000", unavailableStarts: [] },
  { id: 2, name: "Bob", color: "#00ff00", unavailableStarts: [] },
];
const answer = (body) => ({ ok: true, json: async () => body });

const select = () => document.getElementById("staff_select");
const open = () => new EventStaff(select());

beforeEach(() => {
  document.body.innerHTML = `<form><select name="staff_select[]" id="staff_select" multiple></select></form>`;
  select().dataset.staff = JSON.stringify(listed);
});

describe("an opening that has ended", () => {
  const late = () => {
    let settle;
    const promise = new Promise((resolve, reject) => {
      settle = { resolve, reject };
    });
    vi.stubGlobal(
      "fetch",
      vi.fn(() => promise),
    );
    return settle;
  };

  it("draws nothing for a late answer", async () => {
    const settle = late();
    const staff = open();
    const answered = vi.fn();
    const ranking = staff.rank(new URLSearchParams(), answered);
    staff.end();
    const left = select().innerHTML;

    settle.resolve(answer([listed[1]]));
    await ranking;

    expect(answered).not.toHaveBeenCalled();
    expect(select().innerHTML).toBe(left);
    expect(select().tomselect).toBeUndefined();
  });

  it("draws nothing for a late failure", async () => {
    vi.spyOn(console, "error").mockImplementation(() => {});
    const settle = late();
    const staff = open();
    const answered = vi.fn();
    const ranking = staff.rank(new URLSearchParams(), answered);
    staff.end();

    settle.reject(new Error("offline"));
    await ranking;

    expect(answered).not.toHaveBeenCalled();
    expect(select().tomselect).toBeUndefined();
  });
});
