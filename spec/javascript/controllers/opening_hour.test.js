// @vitest-environment happy-dom
import { afterEach, describe, expect, it } from "vitest";
import { Application } from "@hotwired/stimulus";
import OpeningHour from "../../../app/javascript/controllers/opening_hour_controller.js";

let application;
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const $ = (id) => document.getElementById(id);

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
});

const select = (id, target, value) =>
  `<select id="${id}" data-opening-hour-target="${target}">` +
  ["open", "closed", "hidden"]
    .map(
      (state) =>
        `<option ${state === value ? "selected" : ""}>${state}</option>`,
    )
    .join("") +
  "</select>";

async function mount({ week = "open", day = "open", remove = false } = {}) {
  document.body.innerHTML = `
    <div data-controller="opening-hour" data-action="change->opening-hour#update">
      <fieldset id="heading" data-opening-hour-target="heading"></fieldset>
      ${select("week", "week", week)}
      <input type="checkbox" id="remove" data-opening-hour-target="remove" ${remove ? "checked" : ""}>
      <fieldset id="days" data-opening-hour-target="days">
        ${select("monday", "dayState", day)}
        <fieldset id="monday-times" data-opening-hour-target="dayTimes"></fieldset>
        ${select("tuesday", "dayState", "open")}
        <fieldset id="tuesday-times" data-opening-hour-target="dayTimes"></fieldset>
      </fieldset>
    </div>`;
  application = Application.start();
  application.register("opening-hour", OpeningHour);
  await settle();
}

function choose(id, value) {
  $(id).value = value;
  $(id).dispatchEvent(new Event("change", { bubbles: true }));
}

function mark(checked) {
  $("remove").checked = checked;
  $("remove").dispatchEvent(new Event("change", { bubbles: true }));
}

const off = () =>
  ["heading", "days", "monday-times", "tuesday-times"].filter(
    (id) => $(id).disabled,
  );

describe("opening-hour", () => {
  it("leaves an open block on", async () => {
    await mount();
    expect(off()).toEqual([]);
  });

  it.each(["closed", "hidden"])(
    "turns off the times of a day that starts %s, and no other",
    async (state) => {
      await mount({ day: state });
      expect(off()).toEqual(["monday-times"]);
    },
  );

  it("follows a day's state", async () => {
    await mount();
    choose("monday", "closed");
    expect(off()).toEqual(["monday-times"]);
    choose("monday", "open");
    expect(off()).toEqual([]);
  });

  it.each(["closed", "hidden"])(
    "turns off the days of a %s week",
    async (state) => {
      await mount();
      choose("week", state);
      expect(off()).toEqual(["days"]);
      choose("week", "open");
      expect(off()).toEqual([]);
    },
  );

  it("turns off the header and days of a block marked for deletion", async () => {
    await mount({ remove: true });
    expect(off()).toEqual(["heading", "days"]);
  });

  it("keeps a closed week off when the deletion mark is taken back", async () => {
    await mount({ week: "closed" });
    mark(true);
    mark(false);
    expect(off()).toEqual(["days"]);
  });
});
