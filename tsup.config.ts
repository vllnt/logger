import { defineConfig } from "tsup";

export default defineConfig({
  clean: true,
  dts: true,
  entry: {
    convex: "src/convex.ts",
    index: "src/index.ts",
    posthog: "src/posthog.ts",
    testing: "src/testing.ts",
  },
  format: ["esm"],
  splitting: true,
});
