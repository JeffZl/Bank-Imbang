import { defineConfig } from "@playwright/test";

export default defineConfig({
  testDir: "tests/e2e",
  fullyParallel: true,
  workers: 4,
  use: { baseURL: "http://localhost:3100", channel: "chrome" },
  webServer: { command: "pnpm staff", url: "http://localhost:3100", reuseExistingServer: true },
});
