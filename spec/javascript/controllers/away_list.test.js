// @vitest-environment happy-dom
import {
  afterEach,
  beforeEach,
  describe,
  expect,
  it,
  onTestFinished,
  vi,
} from "vitest";
import { Application } from "@hotwired/stimulus";

import { awayElement } from "../../../app/javascript/src/away_list_markup.js";

const { default: AwayList } =
  await import("../../../app/javascript/controllers/away_list_controller.js");

const content = {
  text: "2",
  name: "2 people away, 1:00 to 2:30",
  heading: "Away, 1:00 to 2:30",
  people: () => [
    {
      name: "Bob <b>",
      color: "#0f0",
      entries: [
        {
          id: 7,
          time: "1:00 – 4:00",
          reason: "Class · <i>Room 1</i>",
          editable: true,
        },
      ],
    },
    {
      name: "Ann",
      color: "#f00",
      entries: [{ id: "ext@1", time: "All day", reason: "", editable: false }],
    },
  ],
};

// the real one, for the tests that hold the clock
const { setTimeout: tick } = globalThis;
const settle = () => new Promise((resolve) => tick(resolve, 0));
const $ = (selector) =>
  /** @type {HTMLElement} */ (document.querySelector(selector));
const button = () => /** @type {HTMLButtonElement} */ ($(".away-button"));
const list = () => $(".away-list");
const row = () => $("button.away-row");
const open = () => list().dataset.open === "true";
const expanded = () => button().getAttribute("aria-expanded");
const pointer = (type, target, options = {}) =>
  target.dispatchEvent(
    Object.assign(new Event(type, { bubbles: type === "pointermove" }), {
      pointerType: "mouse",
      buttons: 0,
      ...options,
    }),
  );
const click = (target, options) =>
  target.dispatchEvent(new MouseEvent("click", { bubbles: true, ...options }));
// A press with a mouse: down and up, `by` pixels apart.
const press = ({ x = 0, y = 0, by = 0 } = {}) => {
  pointer("pointerdown", button(), { clientX: x, clientY: y });
  click(button(), { detail: 1, clientX: x, clientY: y + by });
};
// Some browsers give the click of a key the middle of the button as its place.
const pressKey = () => click(button(), { detail: 0, clientY: 300 });
// The mouse moves on the button, with its own button down if `buttons` is 1.
const move = (x, y, buttons = 0) =>
  pointer("pointermove", button(), { clientX: x, clientY: y, buttons });
let application;

// happy-dom has no popovers: these keep what the browser would, which says so
// before it opens or closes one, and does nothing to one closed already.
function stubPopover() {
  const proto = /** @type {any} */ (HTMLElement.prototype);
  const tell = (list, newState) =>
    list.dispatchEvent(Object.assign(new Event("beforetoggle"), { newState }));
  proto.showPopover = function () {
    tell(this, "open");
    this.dataset.open = "true";
  };
  proto.hidePopover = function () {
    if (!this.dataset.open) return;
    tell(this, "closed");
    delete this.dataset.open;
  };
}

beforeEach(async () => {
  stubPopover();
  document.body.innerHTML = `<div id="host"><button id="elsewhere"></button></div>`;
  $("#host").append(awayElement(content));
  application = Application.start();
  application.register("away-list", AwayList);
  await settle();
});

afterEach(() => {
  application.stop();
  document.body.innerHTML = "";
});

describe("the piece", () => {
  it("is a button with its count and name, and lists each row as text", () => {
    press();
    expect(button().textContent).toBe("2");
    expect(button().getAttribute("aria-label")).toBe(
      "2 people away, 1:00 to 2:30",
    );
    expect(list().getAttribute("aria-label")).toBe("Away, 1:00 to 2:30");
    expect($(".away-name").textContent).toBe("Bob <b>");
    expect($(".away-time").textContent).toBe("1:00 – 4:00");
    expect($(".away-reason").textContent).toBe("Class · <i>Room 1</i>");
    expect(document.querySelectorAll(".away-reason")).toHaveLength(1);
    expect($(".away-swatch").style.backgroundColor).toBe("#0f0");
  });

  it("is described by its last line only when it has one", () => {
    expect(list().hasAttribute("aria-describedby")).toBe(false);

    const note = "Not counted: Ann.";
    const other = awayElement({ ...content, notCounted: note });
    const described = other.querySelector(".away-list");
    const id = described.getAttribute("aria-describedby");
    expect(described.querySelector(`#${id}`).textContent).toBe(note);
  });

  it("makes its rows as it opens, once", () => {
    const people = vi.fn(content.people);
    const other = awayElement({ ...content, people });
    $("#host").append(other);
    const [, names] = /** @type {any} */ (other.querySelector(".away-list"))
      .children;
    expect(people).not.toHaveBeenCalled();
    expect(names.children).toHaveLength(0);

    const shown = /** @type {any} */ (other.querySelector(".away-list"));
    shown.showPopover();
    shown.hidePopover();
    shown.showPopover();

    expect(people).toHaveBeenCalledTimes(1);
    expect(names.children).toHaveLength(2);
  });

  it("opens for a click no pointer went down for, as a screen reader sends it", () => {
    click(button(), { detail: 1 });
    expect(open()).toBe(true);
  });

  it("offers only a stored row as a button", () => {
    press();
    expect(document.querySelectorAll("button.away-row")).toHaveLength(1);
    expect($("span.away-row").textContent).toContain("Ann");
  });

  it("names a person with two entries once, each entry opening its own", () => {
    const entry = (id, time) => ({ id, time, reason: "", editable: true });
    const node = awayElement({
      ...content,
      people: () => [
        {
          name: "Bob",
          color: "#0f0",
          entries: [entry("3", "9:00 – 10:00"), entry("4", "10:00 – 11:00")],
        },
      ],
    });
    /** @type {any} */ (node.querySelector(".away-list")).showPopover();
    const rows = [...node.querySelectorAll("li button.away-row")];

    expect(node.querySelectorAll("li")).toHaveLength(1);
    expect(rows.map((each) => each.dataset.awayListIdParam)).toEqual([
      "3",
      "4",
    ]);
    expect(node.querySelectorAll(".away-name")).toHaveLength(1);
    expect(rows[1].querySelector(".visually-hidden").textContent).toBe("Bob");
    expect(rows[1].querySelector(".away-swatch").className).toContain(
      "away-again",
    );
  });
});

describe("pointing at the piece", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    onTestFinished(() => vi.useRealTimers());
  });
  const wait = (ms) => vi.advanceTimersByTime(ms);
  const enter = (options) => pointer("pointerenter", $(".away"), options);
  const leave = (options) => pointer("pointerleave", $(".away"), options);
  const rest = () => {
    move(5, 50);
    wait(150);
  };

  it("opens once the mouse rests, and closes a moment after it left", () => {
    enter();
    move(5, 50);
    wait(149);
    move(6, 51);
    wait(149);
    expect(open()).toBe(false);
    expect(expanded()).toBe("false");

    wait(1);
    expect(open()).toBe(true);
    expect(expanded()).toBe("true");

    leave();
    wait(149);
    enter();
    wait(500);
    expect(open()).toBe(true);

    leave();
    wait(150);
    expect(open()).toBe(false);
    expect(expanded()).toBe("false");
  });

  it("stays closed for a mouse that only crosses it", () => {
    enter();
    move(5, 50);
    leave();
    wait(500);

    expect(open()).toBe(false);
  });

  it("does not open for a finger moving over it, but for a tap, whose lifting leaves it open", () => {
    enter();
    move(5, 50, 1);
    leave();
    wait(500);
    expect(open()).toBe(false);

    pointer("pointerdown", button(), { clientX: 5, clientY: 50 });
    leave();
    click(button(), { detail: 1, clientX: 5, clientY: 50 });
    wait(500);
    expect(open()).toBe(true);
  });

  it("stays where it opened when the mouse rests on the piece again", () => {
    vi.spyOn(document.documentElement, "clientHeight", "get").mockReturnValue(
      900,
    );
    button().getBoundingClientRect = () =>
      /** @type {DOMRect} */ ({ left: 50, right: 78, top: 40 });
    move(5, 100);
    wait(150);
    move(5, 300);
    wait(150);

    expect(list().style.top).toBe("80px");
  });

  it("stays after a press, or while the keyboard is in it, though the mouse leaves", () => {
    press();
    leave();
    wait(500);
    expect(open()).toBe(true);

    list().hidePopover();
    rest();
    row().focus();
    leave();
    wait(500);
    expect(open()).toBe(true);
  });

  it("closes with the mouse again once a press no longer keeps it", () => {
    press();
    list().hidePopover();
    rest();
    leave();
    wait(150);

    expect(open()).toBe(false);
  });

  it("does not open for a piece taken off while the mouse rested on it", async () => {
    const shown = vi.spyOn(
      /** @type {any} */ (HTMLElement.prototype),
      "showPopover",
    );
    move(5, 50);
    $(".away").remove();
    await settle();
    wait(500);

    expect(shown).not.toHaveBeenCalled();
  });

  describe("with a button down, to choose a time on the calendar", () => {
    it("does not open by itself once the button is down", () => {
      move(5, 50);
      wait(149);
      pointer("pointerdown", button(), { clientX: 5, clientY: 50 });
      wait(500);

      expect(open()).toBe(false);
    });

    it("forgets a press without a click (the right button) at the next free move", () => {
      pointer("pointerdown", button(), { clientX: 5, clientY: 50 });
      rest();
      expect(open()).toBe(true);
      leave({ buttons: 1 });

      expect(open()).toBe(true);
    });

    it("opens for a screen reader's click after an earlier drag", () => {
      pointer("pointerdown", button(), { clientX: 5, clientY: 50 });
      move(5, 90, 1);
      move(5, 90);
      leave();
      click(button(), { detail: 1 });

      expect(open()).toBe(true);
    });

    it("stays when text is marked in it and the pointer leaves", () => {
      press({ x: 5, y: 50 });
      leave({ buttons: 1 });
      wait(500);

      expect(open()).toBe(true);
    });

    it("closes as soon as the calendar takes it for a drag, and the release opens nothing", () => {
      rest();
      pointer("pointerdown", button(), { clientX: 5, clientY: 50 });
      move(5, 64, 1);
      expect(open()).toBe(true);
      move(14, 62, 1);
      expect(open()).toBe(false);

      // back where it started
      move(5, 50, 1);
      click(button(), { detail: 1, clientX: 5, clientY: 50 });
      wait(500);
      expect(open()).toBe(false);
    });

    it("closes when it leaves, and coming back does not press", () => {
      rest();
      pointer("pointerdown", button(), { clientX: 5, clientY: 50 });
      leave({ buttons: 1 });
      expect(open()).toBe(false);

      enter({ buttons: 1 });
      move(5, 50, 1);
      click(button(), { detail: 1, clientX: 5, clientY: 50 });
      expect(open()).toBe(false);
    });

    it("stays open while a pointer is down in the list", () => {
      press({ x: 5, y: 50 });
      pointer("pointermove", list(), {
        clientX: 200,
        clientY: 200,
        buttons: 1,
      });

      expect(open()).toBe(true);
    });

    it("takes no notice of a drag that began elsewhere", () => {
      enter({ buttons: 1 });
      move(5, 50, 1);
      move(5, 90, 1);
      leave({ buttons: 1 });
      wait(500);

      expect(open()).toBe(false);
      press();
      expect(open()).toBe(true);
    });
  });
});

describe("pressing the piece", () => {
  it("opens it, also where the hand moved a little", () => {
    press({ x: 5, y: 50, by: 5 });

    expect(open()).toBe(true);
  });

  it("opens it again when it follows the browser closing it", () => {
    press();
    list().hidePopover();
    press();

    expect(open()).toBe(true);
  });

  it("goes on into the first row from the keyboard, or into a list without one", () => {
    pressKey();
    expect(open()).toBe(true);
    expect(document.activeElement).toBe(row());

    row().remove();
    list().hidePopover();
    pressKey();
    expect(document.activeElement).toBe(list());
  });

  it("is needed to open it: the focus alone does not", () => {
    button().focus();

    expect(open()).toBe(false);
  });

  it("holds until the focus goes elsewhere", () => {
    pressKey();
    button().focus();
    expect(open()).toBe(true);
    // to nothing: the browser's own closing covers that
    button().blur();
    expect(open()).toBe(true);

    button().focus();
    $("#elsewhere").focus();
    expect(open()).toBe(false);
    expect(expanded()).toBe("false");
  });

  it("says on the button whether the list is open", () => {
    press();
    expect(expanded()).toBe("true");
    // Escape, or a press elsewhere
    list().hidePopover();
    expect(expanded()).toBe("false");
  });

  it("opens it again on a piece taken off open and put back", async () => {
    press();
    const piece = $(".away");
    piece.remove();
    // the browser closes it without a word
    delete (/** @type {HTMLElement} */ (piece.lastElementChild).dataset.open);
    await settle();
    $("#host").append(piece);
    await settle();

    press();
    expect(open()).toBe(true);
  });
});

describe("the list", () => {
  it("sends the id of the row picked, and closes", async () => {
    const picked = vi.fn();
    $("#host").addEventListener("away-list:pick", (event) =>
      picked(event.detail),
    );
    press();
    // the rows are new: Stimulus takes them up after this turn
    await settle();
    row().click();

    expect(picked).toHaveBeenCalledWith({ id: "7" });
    expect(open()).toBe(false);
  });

  it("keeps a press inside it from the calendar", () => {
    const heard = vi.fn();
    const host = $("#host");
    ["mousedown", "touchstart", "click"].forEach((type) =>
      host.addEventListener(type, heard),
    );
    ["mousedown", "touchstart", "click"].forEach((type) =>
      list().dispatchEvent(new Event(type, { bubbles: true })),
    );

    expect(heard).not.toHaveBeenCalled();
  });

  it("starts near the mouse, so that going straight across reaches it, and moves along", () => {
    vi.spyOn(document.documentElement, "clientHeight", "get").mockReturnValue(
      900,
    );
    const at = (top) =>
      (button().getBoundingClientRect = () =>
        /** @type {DOMRect} */ ({ left: 50, right: 78, top }));
    at(100);
    press({ y: 400 });
    expect(list().style.top).toBe("380px");

    at(40);
    list().dispatchEvent(new Event("scroll"));
    expect(list().style.top).toBe("380px");
    document.dispatchEvent(new Event("scroll"));
    expect(list().style.top).toBe("320px");

    list().hidePopover();
    press({ y: 45 });
    expect(list().style.top).toBe("40px");

    list().hidePopover();
    pressKey();
    expect(list().style.top).toBe("40px");
  });

  it("goes beside the button, at the right where it fits, within the window", () => {
    const sizes = { clientWidth: 600, clientHeight: 300 };
    Object.entries(sizes).forEach(([name, value]) =>
      vi.spyOn(document.documentElement, name, "get").mockReturnValue(value),
    );
    Object.defineProperty(list(), "offsetWidth", { value: 200 });
    Object.defineProperty(list(), "offsetHeight", { value: 100 });
    const place = (left, top) => {
      button().getBoundingClientRect = () =>
        /** @type {DOMRect} */ ({ left, right: left + 28, top });
      window.dispatchEvent(new Event("resize"));
      return [list().style.left, list().style.top];
    };
    press();

    expect(place(50, 40)).toEqual(["78px", "40px"]);
    expect(place(2, -50)).toEqual(["30px", "8px"]);
    // more room at the left, though enough at the right
    expect(place(330, 40)).toEqual(["358px", "40px"]);
    expect(place(500, 280)).toEqual(["300px", "192px"]);
  });

  it("is made narrow enough for the wider side, never over the button", () => {
    vi.spyOn(document.documentElement, "clientWidth", "get").mockReturnValue(
      400,
    );
    Object.defineProperty(list(), "offsetWidth", { value: 200 });
    const place = (left) => {
      button().getBoundingClientRect = () =>
        /** @type {DOMRect} */ ({ left, right: left + 28, top: 40 });
      window.dispatchEvent(new Event("resize"));
      return [list().style.left, list().style.width];
    };
    press();

    expect(place(186)).toEqual(["214px", "178px"]);
    expect(place(190)).toEqual(["8px", "182px"]);
    expect(place(50)).toEqual(["78px", ""]);
  });

  it("leaves a closed list where it is", () => {
    window.dispatchEvent(new Event("resize"));

    expect(list().style.left).toBe("");
  });
});
