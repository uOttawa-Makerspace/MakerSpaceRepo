// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";
import { EventStaff } from "../../../app/javascript/src/event_staff.js";

// The staff field of one opening of the event dialog, with the real TomSelect.

const MARK = "(not on the staff list)";
const listed = [
  { id: 1, name: "Ada", color: "#ff0000", unavailableStarts: [] },
  { id: 2, name: "Bob", color: "#00ff00", unavailableStarts: [] },
];
const answer = (body) => ({ ok: true, json: async () => body });

const select = () => document.getElementById("staff_select");
const options = () =>
  [...select().options].map((o) => [o.value, o.textContent, o.selected]);
const chosen = () => [...select().selectedOptions].map((o) => o.value);
const shown = () =>
  [...document.querySelectorAll("[name='shown_staff[]']")].map((f) => f.value);
const pick = (id) => select().tomselect.addItem(String(id));

// The select as the dialog fills it on opening: the assigned people, selected.
function open(assigned = []) {
  assigned.forEach(([value, name]) => {
    const option = document.createElement("option");
    option.value = value;
    option.textContent = name;
    option.selected = true;
    select().append(option);
  });
  return new EventStaff(select());
}

beforeEach(() => {
  document.body.innerHTML = `<form><select name="staff_select[]" id="staff_select" multiple
    data-unlisted-staff="${MARK}" data-select-person="Select a person"></select></form>`;
  select().dataset.staff = JSON.stringify(listed);
});

describe("the people of an opened event", () => {
  it("keeps one who is not on the list, chosen and marked, through an answer", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => answer([listed[1], listed[0]])),
    );
    const staff = open([
      ["1", "Ada"],
      ["9", "Frank"],
    ]);

    const answered = vi.fn();

    await staff.rank(new URLSearchParams(), answered);

    expect(answered.mock.calls).toEqual([[true]]);
    expect(options()).toEqual([
      ["2", "Bob", false],
      ["1", "Ada", true],
      ["9", `Frank ${MARK}`, true],
    ]);
    expect(select().tomselect.items).toEqual(["1", "9"]);
    // nobody says when they are away
    expect(select().options[2].dataset.unavailableDates).toBe("");
    expect(staff.names).toContain("Frank");
  });

  it("says behind a name that the linked calendar cannot be read", async () => {
    select().dataset.unreadableCalendar = "(a linked calendar cannot be read)";
    vi.stubGlobal(
      "fetch",
      vi.fn(async () =>
        answer([{ ...listed[0], unreadableCalendars: 1 }, listed[1]]),
      ),
    );
    const staff = open([["1", "Ada"]]);

    await staff.rank(new URLSearchParams(), () => {});

    expect(options()).toEqual([
      ["2", "Bob", false],
      ["1", "Ada (a linked calendar cannot be read)", true],
    ]);
    // an automatic title holds the name alone
    expect(staff.names).not.toContain("Ada (a linked calendar cannot be read)");
  });

  it("makes no option of an unassigned event or a deleted account", () => {
    open([
      ["0", "Unassigned"],
      ["null", ""],
    ]);

    expect(options().map(([value]) => value)).toEqual(["1", "2"]);
    expect(shown()).toEqual([""]);
  });

  it("says in the form whom it showed, until the opening ends", () => {
    const staff = open([["9", "Frank"]]);
    pick(2);
    expect(shown()).toEqual(["", "9"]);
    select().dataset.ranked = "start=now";

    staff.end();

    expect(shown()).toEqual([]);
    expect(select().dataset.ranked).toBeUndefined();
  });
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

describe("the type of the entry", () => {
  const asUnavailability = (staff) => {
    select().removeAttribute("multiple");
    staff.followType();
  };
  const asEvent = (staff) => {
    select().setAttribute("multiple", "multiple");
    staff.followType();
  };

  it("leaves nobody chosen for an unavailability", () => {
    const staff = open();
    pick(1);
    pick(2);

    asUnavailability(staff);

    expect(chosen()).toEqual([""]);
    expect(select().options[0].textContent).toBe("Select a person");
    expect(select().tomselect.settings.mode).toBe("single");
    expect(select().tomselect.items).toEqual([]);
  });

  it("does not offer nobody as a choice, also after an answer", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => answer([listed[1], listed[0]])),
    );
    const staff = open();
    asUnavailability(staff);

    await staff.rank(new URLSearchParams(), () => {});
    expect(chosen()).toEqual([""]);
    expect(Object.keys(select().tomselect.options)).toEqual(["1", "2"]);

    pick(2);
    await staff.rank(new URLSearchParams(), () => {});
    expect(chosen()).toEqual(["2"]);
  });

  it("gives an event back the people it had", () => {
    const staff = open([
      ["1", "Ada"],
      ["2", "Bob"],
    ]);
    asUnavailability(staff);
    pick(2);

    asEvent(staff);

    expect(chosen()).toEqual(["1", "2"]);
    expect(select().tomselect.settings.mode).toBe("multi");
  });

  it("keeps the person chosen for an unavailability when the event had nobody", () => {
    const staff = open();
    asUnavailability(staff);
    pick(2);

    asEvent(staff);

    expect(chosen()).toEqual(["2"]);
  });

  it("keeps the picker when the number of people does not change", () => {
    const staff = open();
    const picker = select().tomselect;

    asEvent(staff);

    expect(select().tomselect).toBe(picker);
  });
});
