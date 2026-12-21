// @vitest-environment happy-dom
import { afterEach, expect, it, vi } from "vitest";

// How file_upload.js starts depends on whether the page is still loading
// when the module runs.
const page = () => {
  document.body.innerHTML = `
    <input type="file" id="in" data-file-upload-helper name="a[]"
           data-file-upload-preview-selector="#preview">
    <div id="preview"></div>`;
  return document.getElementById("in");
};

afterEach(() => {
  delete document.readyState;
  vi.resetModules();
});

it("waits for the page to finish loading before setting inputs up", async () => {
  Object.defineProperty(document, "readyState", {
    configurable: true,
    get: () => "loading",
  });
  const input = page();
  await import("../../app/javascript/src/file_upload.js");
  expect(input.dataset.fileUploadInitialized).toBeUndefined();
  document.dispatchEvent(new Event("DOMContentLoaded"));
  expect(input.dataset.fileUploadInitialized).toBe("true");
});

it("sets inputs up at once on a page that has already loaded", async () => {
  expect(document.readyState).not.toBe("loading");
  const input = page();
  await import("../../app/javascript/src/file_upload.js");
  expect(input.dataset.fileUploadInitialized).toBe("true");
  expect(input.dataset.fileUploadPrefix).toBe("a");
});
