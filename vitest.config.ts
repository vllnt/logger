import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    globals: true,
    // Shared dev hosts: keep test parallelism low.
    maxWorkers: 2,
  },
});
