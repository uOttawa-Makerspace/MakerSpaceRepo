// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";
import { EVENT_MODAL_HTML } from "./event_modal_fixture.js";

const shown = [];
vi.mock("bootstrap", () => ({
  Modal: class {
    static getOrCreateInstance(el) {
      return new this(el);
    }
    constructor(el) {
      this.el = el;
    }
    show() {
      shown.push(this.el.id);
    }
  },
}));

const { addEventClick, eventClick, eventCreate } =
  await import("../../../app/javascript/src/calendar_helper.js");

const $ = (id) => document.getElementById(id);
const form = () => document.querySelector("#eventModal form");

// A FullCalendar EventImpl reduced to what eventClick reads.
function fcEvent(overrides = {}) {
  const { props = {}, def = {}, ...rest } = overrides;
  return {
    id: "event-12",
    allDay: false,
    startStr: "2027-03-17T10:00:00-04:00",
    endStr: "2027-03-17T11:30:00-04:00",
    end: new Date("2027-03-17T11:30:00-04:00"),
    _def: {
      title: "✎ Team sync",
      extendedProps: { eventType: "meeting", ...props },
      ...def,
    },
    ...rest,
  };
}

beforeEach(() => {
  document.body.innerHTML = EVENT_MODAL_HTML;
  $("eventModal").dataset.ready = "true";
  shown.length = 0;
  vi.restoreAllMocks();
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => ({ ok: true, json: async () => [] })),
  );
});

describe("addEventClick", () => {
  it("resets a modal that was left in edit mode", () => {
    $("title").value = "old";
    $("description").value = "old text";
    form().action = "/admin/events/5";
    const method = document.createElement("input");
    method.name = "_method";
    form().appendChild(method);
    $("recurrence_frequency").value = "DAILY";
    $("recurrence_options").style.display = "block";
    $("day_MO").checked = true;
    $("all_day_checkbox").checked = true;
    $("end_time_field").disabled = true;
    $("eventModalLabel").textContent = "Edit Event";
    $("save_button").value = "Update";

    addEventClick();

    expect($("title").value).toBe("");
    expect($("description").value).toBe("");
    expect(form().action).toContain("/admin/events");
    expect(form().action).not.toContain("/admin/events/5");
    expect(form().querySelector('input[name="_method"]')).toBeNull();
    expect($("recurrence_frequency").value).toBe("");
    expect($("recurrence_options").style.display).toBe("none");
    expect($("day_MO").checked).toBe(false);
    expect($("all_day_checkbox").checked).toBe(false);
    expect($("end_time_field").disabled).toBe(false);
    expect($("eventModalLabel").textContent).toBe("Add Event");
    expect($("save_button").value).toBe("Save Draft");
    expect($("publish_and_delete_forms").style.display).toBe("none");
  });

  it("moves the save button back out of the scope menu", () => {
    $("dropdown_save_button_container").appendChild($("save_button"));
    addEventClick();
    expect($("save_button_container").contains($("save_button"))).toBe(true);
    expect($("update_dropdown").style.display).toBe("none");
  });

  it("names the fields for an event and makes the staff select multiple", () => {
    addEventClick();
    expect($("title").name).toBe("event[title]");
    expect($("start_time_field").name).toBe("event[utc_start_time]");
    expect($("end_time_field").name).toBe("event[utc_end_time]");
    expect($("recurrence_rule_field").name).toBe("event[recurrence_rule]");
    expect($("staff_select").name).toBe("staff_select[]");
    expect($("staff_select").hasAttribute("multiple")).toBe(true);
    expect(
      document.querySelector("#eventModal input[type=hidden][value='7']").name,
    ).toBe("event[space_id]");
  });

  it("leaves the staff list to the event form and asks the server for nothing", async () => {
    addEventClick();
    await Promise.resolve();
    expect(fetch).not.toHaveBeenCalled();
    expect($("staff_select").options.length).toBe(0);
  });

  it("points the form at unavailabilities when that type is chosen, and back", () => {
    addEventClick();
    $("event_type_select").value = "unavailability";
    $("event_type_select").dispatchEvent(new Event("change"));
    expect(form().action).toContain("/staff/unavailabilities");
    expect($("title").name).toBe("staff_unavailability[title]");
    expect($("staff_select").name).toBe("staff_unavailability[user_id]");
    expect($("staff_select").hasAttribute("multiple")).toBe(false);

    $("event_type_select").value = "meeting";
    $("event_type_select").dispatchEvent(new Event("change"));
    expect(form().action).toContain("/admin/events");
    expect($("title").name).toBe("event[title]");
    expect($("staff_select").hasAttribute("multiple")).toBe(true);
  });

  it("shows the training fields only for the training type", () => {
    addEventClick();
    $("event_type_select").value = "training";
    $("event_type_select").dispatchEvent(new Event("change"));
    expect($("training-fields").style.display).toBe("block");
    $("event_type_select").value = "other";
    $("event_type_select").dispatchEvent(new Event("change"));
    expect($("training-fields").style.display).toBe("none");
  });

  it("keeps the edit URL when the type changes during an edit", () => {
    eventClick(fcEvent());
    $("event_type_select").value = "other";
    $("event_type_select").dispatchEvent(new Event("change"));
    expect(form().action).toContain("/admin/events/12");
  });
});

describe("eventClick", () => {
  it("ignores an event without a type", () => {
    eventClick(fcEvent({ props: { eventType: undefined } }));
    expect(shown).toEqual([]);
    expect($("eventModalLabel").textContent).toBe("Add Event");
  });

  // a key pressed twice reaches the entry again before the dialog has the focus
  it.each(["opening", "true", "closing"])(
    "leaves a dialog that is opening, open or closing alone (shown: %s)",
    (state) => {
      $("eventModal").dataset.shown = state;

      eventClick(fcEvent());

      expect(shown).toEqual([]);
      expect($("eventModalLabel").textContent).toBe("Add Event");
    },
  );

  it("opens the modal in edit mode for an event", () => {
    eventClick(fcEvent({ props: { description: "Weekly" } }));

    expect(shown).toEqual(["eventModal"]);
    expect($("eventModalLabel").textContent).toBe("Edit Event");
    expect(form().action).toContain("/admin/events/12");
    expect(form().querySelector('input[name="_method"]').value).toBe("patch");
    expect($("title").value).toBe("Team sync");
    expect($("description").value).toBe("Weekly");
    expect($("event_type_select").value).toBe("meeting");
    expect($("event_type_select").disabled).toBe(false);
    expect($("save_button").value).toBe("Update");
    expect($("publish_and_delete_forms").style.display).toBe("flex");
    expect($("delete_single_form").action).toContain(
      "/admin/events/12/delete_with_scope",
    );
    expect($("delete_following_form").style.display).toBe("none");
    expect($("delete_all_form").style.display).toBe("none");
  });

  it("writes the start and end in Toronto time", () => {
    eventClick(fcEvent());
    expect($("start_time_field").value).toBe("2027-03-17T10:00");
    expect($("end_time_field").value).toBe("2027-03-17T11:30");
    expect($("end_time_field").disabled).toBe(false);
    expect($("all_day_checkbox").checked).toBe(false);
  });

  it("defaults the end to one hour after the start when the event has none", () => {
    eventClick(fcEvent({ end: null, endStr: "" }));
    expect($("end_time_field").value).toBe("2027-03-17T11:00");
  });

  // FullCalendar drops the end of an occurrence whose wall-clock end is its start: one real hour from the first
  // 01:30 of the night the clocks go back.
  it("ends an occurrence FullCalendar gives no end one wall-clock hour after its start on the night the clocks go back", () => {
    eventClick(
      fcEvent({
        startStr: "2027-11-07T01:30:00-04:00",
        end: null,
        endStr: "",
      }),
    );
    expect($("start_time_field").value).toBe("2027-11-07T01:30");
    expect($("end_time_field").value).toBe("2027-11-07T02:30");
  });

  it("checks all-day and locks the end field", () => {
    eventClick(
      fcEvent({
        allDay: true,
        startStr: "2027-03-17",
        endStr: "2027-03-18",
        end: new Date("2027-03-18T00:00:00"),
      }),
    );
    expect($("all_day_checkbox").checked).toBe(true);
    expect($("end_time_field").disabled).toBe(true);
    expect($("start_time_field").value).toMatch(/^2027-03-17T/);
  });

  it("gives an all-day event without an end a one-day span", () => {
    eventClick(
      fcEvent({ allDay: true, startStr: "2027-03-17", end: null, endStr: "" }),
    );
    expect($("end_time_field").value).toMatch(/^2027-03-18T/);
  });

  it("fills the training fields", () => {
    eventClick(
      fcEvent({
        props: {
          eventType: "training",
          // strings: happy-dom does not coerce numbers when assigning a select value
          trainingId: "3",
          language: "en",
          course_name: { id: "9" },
        },
      }),
    );
    expect($("training-fields").style.display).toBe("block");
    expect($("training_select").value).toBe("3");
    expect($("language_select").value).toBe("en");
    expect($("course_select").value).toBe("9");
  });

  it("lists the assigned staff as selected options", () => {
    eventClick(
      fcEvent({
        props: {
          assignedUsers: [
            { id: 4, name: "Wanda" },
            { id: 0, name: "Unassigned" },
          ],
        },
      }),
    );
    const options = [...$("staff_select").options];
    expect(options.map((o) => [o.value, o.textContent, o.selected])).toEqual([
      ["4", "Wanda", true],
      ["0", "Unassigned", true],
    ]);
    expect($("staff_select").name).toBe("staff_select[]");
  });

  it("offers to publish a draft and hides the button otherwise", () => {
    eventClick(fcEvent({ props: { draft: true } }));
    expect($("publish_form").style.display).toBe("block");
    expect($("publish_form").action).toContain("/admin/events/12/publish");
    eventClick(fcEvent({ props: { draft: false } }));
    expect($("publish_form").style.display).toBe("none");
  });

  it("offers to unpublish a published event and hides the button for a draft", () => {
    eventClick(fcEvent({ props: { draft: false } }));
    expect($("unpublish_form").style.display).toBe("block");
    expect($("unpublish_form").action).toContain(
      "/admin/events/12/publication",
    );
    eventClick(fcEvent({ props: { draft: true } }));
    expect($("unpublish_form").style.display).toBe("none");
  });

  // the repeat fields of a series, as the feed sends them
  const repeating = (frequency, weekdays = [], until = null) =>
    fcEvent({ props: { series: { frequency, weekdays, until } } });

  it("leaves no end date, weekdays or rule of the previous series when a series without an end is opened next", () => {
    eventClick(repeating("WEEKLY", ["MO", "WE"], "2027-03-31"));
    expect($("recurrence_until").value).toBe("2027-03-31");

    eventClick(repeating("DAILY"));

    expect($("recurrence_frequency").value).toBe("DAILY");
    expect($("recurrence_until").value).toBe("");
    expect($("weekly_options").style.display).toBe("none");
    expect($("day_MO").checked).toBe(false);
    expect($("day_WE").checked).toBe(false);
    expect($("recurrence_rule_field").value).not.toContain("UNTIL");
  });

  it("restores a repeat rule from the series the feed sends", () => {
    eventClick(repeating("WEEKLY", ["MO", "WE"], "2027-03-31"));
    expect($("recurrence_frequency").value).toBe("WEEKLY");
    expect($("recurrence_options").style.display).toBe("block");
    expect($("weekly_options").style.display).toBe("block");
    expect($("day_MO").checked).toBe(true);
    expect($("day_WE").checked).toBe(true);
    expect($("day_TU").checked).toBe(false);
    expect($("recurrence_until").value).toBe("2027-03-31");
    // the field holds the rule as stored, from the clicked occurrence's start
    expect($("recurrence_rule_field").value).toBe(
      "DTSTART;TZID=America/Toronto:20270317T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE;UNTIL=20270401T035959Z",
    );
    expect($("delete_following_form").style.display).toBe("block");
    expect($("delete_all_form").style.display).toBe("block");
    expect($("update_dropdown").style.display).toBe("block");
    expect($("dropdown_save_button_container").contains($("save_button"))).toBe(
      true,
    );
  });

  it("offers to delete a series whose repeat cannot be read whole, and not from one day on", () => {
    eventClick(fcEvent({ props: { unreadableSeries: true } }));

    expect($("delete_all_form").style.display).toBe("block");
    expect($("delete_following_form").style.display).toBe("none");
    expect($("delete_single_form").style.display).not.toBe("none");
    expect($("update_dropdown").style.display).toBe("none");
  });

  it("restores a daily and a monthly rule", () => {
    eventClick(repeating("DAILY"));
    expect($("recurrence_frequency").value).toBe("DAILY");
    expect($("weekly_options").style.display).toBe("none");
    eventClick(repeating("MONTHLY"));
    expect($("recurrence_frequency").value).toBe("MONTHLY");
  });

  it("fills the title from the stored title rather than the calendar label", () => {
    eventClick(
      fcEvent({
        def: { title: "🚫 Wanda Worker - Lecture" },
        props: { eventType: "unavailability", title: "Lecture", userId: 3 },
      }),
    );
    expect($("title").value).toBe("Lecture");
  });

  it("leaves the title field empty for an entry whose stored title is null", () => {
    eventClick(
      fcEvent({
        def: { title: "🚫 Wanda Worker - " },
        props: { eventType: "unavailability", title: null, userId: 3 },
      }),
    );
    expect($("title").value).toBe("");
  });

  it("falls back to the label without its pencil when no stored title is sent", () => {
    eventClick(fcEvent({ def: { title: "✎ Team sync" } }));
    expect($("title").value).toBe("Team sync");
  });

  it("notes the times it filled, and forgets them when the dialog opens for a new event", () => {
    eventClick(fcEvent());
    expect($("keep_series_times").dataset.filled).toBe(
      "2027-03-17T10:00|2027-03-17T11:30|false",
    );
    addEventClick();
    expect($("keep_series_times").dataset.filled).toBeUndefined();
  });

  // else a new event opened after a series would skip the check of its end
  it("forgets the repeat it filled when the dialog opens for a new event", () => {
    eventClick(repeating("DAILY"));
    expect($("keep_series_repeat").dataset.filled).toBeDefined();
    addEventClick();
    expect($("keep_series_repeat").dataset.filled).toBeUndefined();
  });

  it("sets the date every delete form sends", () => {
    eventClick(fcEvent());
    const values = [...document.querySelectorAll(".delete_start_date")].map(
      (i) => i.value,
    );
    expect(values).toEqual([
      "2027-03-17T14:00:00.000Z",
      "2027-03-17T14:00:00.000Z",
    ]);
  });

  it("sends the clicked occurrence's start with the edit form", () => {
    eventClick(fcEvent());
    expect(new FormData(form()).get("start_date")).toBe(
      "2027-03-17T14:00:00.000Z",
    );
  });

  it("opens an unavailability with the type locked, its own URLs and its owner", () => {
    eventClick(
      fcEvent({
        id: "31@1805202000",
        props: {
          eventType: "unavailability",
          recordId: 31,
          series: null,
          occurrenceStart: "2027-03-17T13:00:00Z",
          userId: 4,
          name: "Wanda Worker (Admin)",
          draft: true,
        },
      }),
    );
    expect($("eventModalLabel").textContent).toBe("Edit Unavailability");
    expect(form().action).toContain("/staff/unavailabilities/31");
    expect($("event_type_select").value).toBe("unavailability");
    expect($("event_type_select").disabled).toBe(true);
    const note = (id) =>
      $(id).parentElement.querySelector(".lock-indicator").textContent;
    expect(note("event_type_select")).toContain(
      "Unavailability type cannot be changed",
    );
    expect(note("staff_select")).toBe("The person cannot be changed");
    for (const id of ["event_type_select", "staff_select"]) {
      const lock = $(id).parentElement.querySelector(".lock-indicator");
      expect($(id).getAttribute("aria-describedby")).toBe(lock.id);
      expect(lock.querySelector("i.fa-lock").getAttribute("aria-hidden")).toBe(
        "true",
      );
    }
    expect($("staff_select").disabled).toBe(true);
    expect(
      form().querySelector('input[name="staff_unavailability[event_type]"]')
        .value,
    ).toBe("unavailability");
    expect($("title").name).toBe("staff_unavailability[title]");
    expect($("staff_select").name).toBe("staff_unavailability[user_id]");
    expect($("staff_select").hasAttribute("multiple")).toBe(false);
    expect(
      [...$("staff_select").options].map((o) => [o.value, o.textContent]),
    ).toEqual([["4", "Wanda Worker"]]);
    expect($("publish_form").style.display).toBe("none");
    expect($("unpublish_form").style.display).toBe("none");
    expect($("delete_single_form").action).toContain(
      "/staff/unavailabilities/31/delete_with_scope",
    );
    expect($("delete_following_form").style.display).toBe("none");
    expect(
      [...document.querySelectorAll(".delete_start_date")].map((i) => i.value),
    ).toEqual(["2027-03-17T13:00:00Z", "2027-03-17T13:00:00Z"]);
  });

  it("restores the repeat of an unavailability series from what the feed sent", () => {
    eventClick(
      fcEvent({
        id: "31@1805202000",
        props: {
          eventType: "unavailability",
          recordId: 31,
          occurrenceStart: "2027-03-17T14:00:00Z",
          series: {
            frequency: "WEEKLY",
            weekdays: ["MO", "WE"],
            until: "2027-03-31",
          },
          userId: 4,
        },
      }),
    );
    expect($("recurrence_frequency").value).toBe("WEEKLY");
    expect($("weekly_options").style.display).toBe("block");
    expect($("day_MO").checked).toBe(true);
    expect($("day_WE").checked).toBe(true);
    expect($("day_TU").checked).toBe(false);
    expect($("recurrence_until").value).toBe("2027-03-31");
    expect($("recurrence_rule_field").value).toBe(
      "DTSTART;TZID=America/Toronto:20270317T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE;UNTIL=20270401T035959Z",
    );
    expect($("delete_following_form").style.display).toBe("block");
    expect($("delete_all_form").action).toContain(
      "/staff/unavailabilities/31/delete_with_scope",
    );
  });

  it("falls back to 'User' when the unavailability has no owner name", () => {
    eventClick(
      fcEvent({
        id: "31",
        props: { eventType: "unavailability", recordId: 31, userId: 4 },
      }),
    );
    expect($("staff_select").options[0].textContent).toBe("User");
  });

  it("removes the lock again when the next modal is opened for a new event", () => {
    eventClick(
      fcEvent({
        id: "31",
        props: { eventType: "unavailability", recordId: 31, userId: 4 },
      }),
    );
    addEventClick();
    expect($("event_type_select").disabled).toBe(false);
    expect($("staff_select").disabled).toBe(false);
    expect(document.querySelector(".lock-indicator")).toBeNull();
    expect(document.querySelector("[aria-describedby]")).toBeNull();
    expect(
      form().querySelector('input[name="staff_unavailability[event_type]"]'),
    ).toBeNull();
  });
});

describe("the scope of a save", () => {
  const offered = () =>
    [...document.querySelectorAll('[name="update_scope"]')].map(
      (radio) => !radio.disabled,
    );
  const series = { frequency: "DAILY", weekdays: [], until: null };

  it("is sent only while the dialog shows a series", () => {
    eventClick(fcEvent());
    expect(offered()).toEqual([false, false]);
    eventClick(fcEvent({ props: { series } }));
    expect(offered()).toEqual([true, true]);
    addEventClick();
    expect(offered()).toEqual([false, false]);
    // a repeat that cannot be read is still answered about its rule
    eventClick(fcEvent({ props: { unreadableSeries: true } }));
    expect(offered()).toEqual([true, true]);
  });
});

describe("eventCreate", () => {
  it("copies the dragged range into the form, clicks the add button and resets", () => {
    const click = vi.fn();
    $("addEventButton").addEventListener("click", click);
    eventCreate({
      startStr: "2027-03-17T10:00:00-04:00",
      endStr: "2027-03-17T12:00:00-04:00",
    });

    expect(click).toHaveBeenCalledTimes(1);
    // the reset that follows the click leaves the dragged times in place
    expect($("start_time_field").value).toBe("2027-03-17T10:00");
    expect($("end_time_field").value).toBe("2027-03-17T12:00");
    expect($("save_button").value).toBe("Save Draft");
  });
});

describe("before the modal is ready", () => {
  beforeEach(() => {
    delete $("eventModal").dataset.ready;
  });

  it("does not open the modal for a clicked event", () => {
    eventClick(fcEvent());

    expect(shown).toEqual([]);
    expect($("eventModalLabel").textContent).not.toBe("Edit Event");
  });

  it("does not touch the form or click Add Event for a dragged range", () => {
    const click = vi.fn();
    const unselect = vi.fn();
    $("addEventButton").addEventListener("click", click);
    eventCreate({
      startStr: "2027-03-17T10:00:00-04:00",
      endStr: "2027-03-17T12:00:00-04:00",
      view: { calendar: { unselect } },
    });

    expect(click).not.toHaveBeenCalled();
    expect($("start_time_field").value).toBe("");
    expect(unselect).toHaveBeenCalledTimes(1);
  });

  it("works again once the modal is marked ready", () => {
    $("eventModal").dataset.ready = "true";
    eventClick(fcEvent());

    expect(shown).toEqual(["eventModal"]);
  });
});
