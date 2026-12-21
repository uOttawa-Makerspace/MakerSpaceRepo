// @vitest-environment happy-dom
import { beforeEach, describe, expect, it, vi } from "vitest";

const $ = (id) => document.getElementById(id);

let fetchMock;
beforeEach(() => {
  fetchMock = vi.fn(async (url) => new Response(`badge for ${url}`));
  vi.stubGlobal("fetch", fetchMock);
  vi.resetModules();
});

async function load(html) {
  document.body.innerHTML = html;
  await import("../../../app/javascript/entrypoints/generate_acquired_badge.js");
}

const FORM = `
  <input id="training_id_field" value="3"><select id="training_level_field">
    <option value="Beginner">Beginner</option><option value="Gold" selected>Gold</option>
  </select>
  <div id="badge-acquired-text"></div>`;

describe("acquired badge text", () => {
  it("asks for the badge of the chosen training and level when the page loads", async () => {
    await load(FORM);
    await vi.waitFor(() =>
      expect($("badge-acquired-text").textContent).not.toBe(""),
    );
    expect(fetchMock).toHaveBeenCalledWith(
      "/proficient_projects/generate_acquired_badge?training_id=3&level=Gold",
      { headers: { Accept: "text/plain, text/html" } },
    );
  });

  it("asks again when the training or the level changes", async () => {
    await load(FORM);
    $("training_level_field").value = "Beginner";
    $("training_level_field").dispatchEvent(new Event("change"));
    $("training_id_field").value = "4";
    $("training_id_field").dispatchEvent(new Event("change"));
    await vi.waitFor(() => expect(fetchMock).toHaveBeenCalledTimes(3));
    expect(fetchMock.mock.calls.map(([url]) => url.split("?")[1])).toEqual([
      "training_id=3&level=Gold",
      "training_id=3&level=Beginner",
      "training_id=4&level=Beginner",
    ]);
    await vi.waitFor(() =>
      expect($("badge-acquired-text").textContent).toContain("training_id=4"),
    );
    expect($("badge-acquired-text").querySelectorAll("p")).toHaveLength(1);
  });

  it("asks nothing on a page without the whole form", async () => {
    await load(
      '<input id="training_id_field" value="3"><div id="badge-acquired-text"></div>',
    );
    $("training_id_field").dispatchEvent(new Event("change"));
    await Promise.resolve();
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
