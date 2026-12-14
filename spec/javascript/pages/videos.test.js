// @vitest-environment happy-dom
import { beforeEach, describe, expect, it } from "vitest";

await import("../../../app/javascript/entrypoints/videos.js");

const $ = (id) => document.getElementById(id);

beforeEach(() => {
  document.body.innerHTML = `
    <select id="select_proficient_id"><option value="">-</option><option value="12">PP</option></select>
    <p id="proficient_project"></p>
    <div id="choose_video" class="d-none"></div>
    <input id="video"><span id="video-name"></span>
    <select id="select_module_id"><option value="">-</option><option value="7">LM</option></select>
    <p id="learning_module"></p>
    <div id="choose_video_2" class="d-none"></div>
    <input id="video-2"><span id="video-name-2"></span>`;
});

describe("video upload page (inline handlers on window)", () => {
  it("names the chosen proficient project and shows the video picker", () => {
    $("select_proficient_id").value = "12";
    window.setProficientProject();
    expect($("proficient_project").textContent).toBe(
      "Proficient Project id chosen: 12",
    );
    expect($("choose_video").classList.contains("d-none")).toBe(false);
  });

  it("hides the video picker again when no proficient project is chosen", () => {
    $("choose_video").classList.remove("d-none");
    window.setProficientProject();
    expect($("proficient_project").textContent).toBe(
      "Proficient Project id chosen: ",
    );
    expect($("choose_video").classList.contains("d-none")).toBe(true);
  });

  it("names the chosen learning module and shows its video picker", () => {
    $("select_module_id").value = "7";
    window.setLearningModule();
    expect($("learning_module").textContent).toBe(
      "Learning Module id chosen: 7",
    );
    expect($("choose_video_2").classList.contains("d-none")).toBe(false);

    $("select_module_id").value = "";
    window.setLearningModule();
    expect($("choose_video_2").classList.contains("d-none")).toBe(true);
  });

  it("shows the value of each video field as its file name", () => {
    $("video").value = "C:\\fakepath\\a.mp4";
    window.fetch_attachment_name();
    expect($("video-name").textContent).toBe("C:\\fakepath\\a.mp4");
    $("video-2").value = "b.mp4";
    window.fetch_attachment_name_2();
    expect($("video-name-2").textContent).toBe("b.mp4");
  });
});
