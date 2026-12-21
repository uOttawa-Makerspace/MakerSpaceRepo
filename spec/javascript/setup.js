import { afterAll, afterEach, vi } from "vitest";

import { watchBootstrapTimers } from "./bootstrap_timers.js";

// Fake timers never outlive the example that turned them on, even when it fails.
afterEach(() => {
  vi.useRealTimers();
});

// A test file fails when it leaves a Bootstrap timer running past its end.
afterAll(watchBootstrapTimers());
