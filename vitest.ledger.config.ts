import { defineConfig } from "vitest/config";

const shared = { testTimeout: 60_000, hookTimeout: 60_000 };
const load = "tests/ledger/concurrency.test.ts";

// These use the development project over the network.
export default defineConfig({
  test: {
    projects: [
      {
        test: {
          ...shared,
          name: "rules",
          include: ["tests/ledger/**/*.test.ts"],
          exclude: [load],
          sequence: { groupOrder: 0 },
        },
      },
      // Afterwards and alone: it uses all of the small database server, so
      // ordinary requests beside it would run into their time limit.
      { test: { ...shared, name: "load", include: [load], sequence: { groupOrder: 1 } } },
    ],
  },
});
