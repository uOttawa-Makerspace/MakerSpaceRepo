import { resolve } from "node:path";
import { beforeAll, describe, expect, it } from "vitest";
import {
  defaultAllowedOrigins,
  isFileLoadingAllowed,
  resolveConfig,
} from "vite";

// What the Vite dev server gives to whom (server in vite.config.ts).
describe("the Vite dev server", () => {
  let config;

  beforeAll(async () => {
    config = await resolveConfig({}, "serve", "development");
  });

  const served = (path) =>
    isFileLoadingAllowed(config, resolve(config.root, "../..", path));

  it("keeps Vite's own rules for who may ask", () => {
    expect(config.server.cors).toEqual({ origin: defaultAllowedOrigins });
    expect(config.server.allowedHosts).not.toBe(true);
    expect(config.server.allowedHosts).not.toContain("example.org");
  });

  it.each([
    "app/javascript/entrypoints/application.js",
    "node_modules/bootstrap/dist/js/bootstrap.esm.js",
    "app/components/example.css",
  ])("serves %s", (path) => {
    expect(served(path)).toBe(true);
  });

  it.each([
    "README.md",
    "config/database.yml",
    "log/development.log",
    "storage/upload",
    "tmp/copy.sql",
    "application.js",
    "../outside.js",
    ".env",
    "app/.env",
  ])("does not serve %s", (path) => {
    expect(served(path)).toBe(false);
  });
});
