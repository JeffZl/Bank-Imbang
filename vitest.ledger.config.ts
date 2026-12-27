import { defineConfig } from "vitest/config";

// These tests use the network and the development project, so they are not part
// of `pnpm check`. The project is in Ireland, where a new connection can take over
// ten seconds, so the time limits are generous.
export default defineConfig({
  test: { include: ["tests/ledger/**/*.test.ts"], testTimeout: 60_000, hookTimeout: 60_000 },
});
