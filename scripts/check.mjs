// Runs every check at the same time and prints each result as it finishes.
import { spawn, spawnSync } from "node:child_process";

// The Dart translations are generated and not committed, and `flutter test` does
// not rebuild them, so do that before anything reads them.
const generated = spawnSync("flutter gen-l10n", {
  cwd: "apps/mobile",
  shell: true,
  encoding: "utf8",
});
if (generated.status !== 0) {
  console.error(generated.stdout + generated.stderr);
  process.exit(1);
}

const tasks = {
  "staff: typecheck": "pnpm --filter staff typecheck",
  "staff: lint": "pnpm --filter staff lint",
  "shared: typecheck": "pnpm --filter staff exec tsc -p ../../tsconfig.json",
  "shared: unit tests": "pnpm exec vitest run",
  "mobile: analyze": "cd apps/mobile && flutter analyze",
  "mobile: tests": "cd apps/mobile && flutter test",
};

const results = await Promise.all(
  Object.entries(tasks).map(
    ([name, command]) =>
      new Promise((resolve) => {
        const started = Date.now();
        const child = spawn(command, { shell: true });
        let output = "";
        child.stdout.on("data", (data) => (output += data));
        child.stderr.on("data", (data) => (output += data));
        child.on("close", (code) => {
          const seconds = ((Date.now() - started) / 1000).toFixed(1);
          console.log(`${code === 0 ? "ok  " : "FAIL"} ${name} (${seconds}s)`);
          if (code !== 0) console.log(output);
          resolve(code === 0);
        });
      }),
  ),
);

process.exit(results.every(Boolean) ? 0 : 1);
