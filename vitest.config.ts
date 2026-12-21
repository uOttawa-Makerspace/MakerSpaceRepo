import { defineConfig } from "vitest/config";

// Unit tests for pure functions in app/javascript. Browser behaviour is
// covered by the Capybara system specs; this is only for logic that needs no DOM.
// yarn test:js:coverage measures line, branch, function and statement coverage of
// app/javascript from these unit tests only, and fails below the thresholds.
export default defineConfig({
  test: {
    environment: "node",
    setupFiles: ["spec/javascript/setup.js"],
    globalSetup: ["spec/javascript/global_setup.js"],
    // stubs and fake timers from one example never reach the next
    unstubGlobals: true,
    restoreMocks: true,
    include: ["spec/javascript/**/*.test.{js,ts}"],
    // @fullcalendar/rrule reads the rrule package's named exports, which Node
    // only exposes when the plugin is bundled by Vite like the browser build.
    server: { deps: { inline: ["@fullcalendar/rrule"] } },
    coverage: {
      provider: "istanbul",
      include: ["app/javascript/**/*.{js,ts}"],
      reportsDirectory: "coverage/js",
      reporter: ["text-summary", "json-summary", "html"],
      // the floor of the measured figures; raise them as coverage rises
      thresholds: {
        lines: 97.6,
        branches: 97.8,
        functions: 98.0,
        statements: 97.7,
      },
    },
  },
});
