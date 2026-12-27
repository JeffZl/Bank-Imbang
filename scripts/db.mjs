// Runs Supabase commands against one named cloud project, never a "linked" one.
// Usage: node scripts/db.mjs <push|config|types> [live] [--yes]
import { spawnSync } from "node:child_process";
import { existsSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("..", import.meta.url)));
if (existsSync(".env")) process.loadEnvFile(".env");

const [command, target = "dev"] = process.argv.slice(2);
const { SUPABASE_DEV_REF: dev, SUPABASE_LIVE_REF: live } = process.env;
const ref = target === "live" ? live : dev;

function stop(message) {
  console.error(message);
  process.exit(1);
}

if (!["push", "config", "types"].includes(command) || !["dev", "live"].includes(target)) {
  stop("Usage: node scripts/db.mjs <push|config|types> [live]");
}
if (!/^[a-z]{20}$/.test(ref ?? "")) {
  stop(`Set SUPABASE_${target.toUpperCase()}_REF in .env. See .env.example.`);
}
if (dev === live) stop("The development and live projects must be different.");

// With a connection string, `push` and `types` also work when the signed-in CLI
// account cannot see the project. `config` always needs that account.
const databaseUrl = target === "dev" ? process.env.DEV_DATABASE_URL : undefined;
if (databaseUrl && !databaseUrl.includes(ref)) {
  stop("DEV_DATABASE_URL does not belong to SUPABASE_DEV_REF.");
}
const remote = databaseUrl && command !== "config" ? databaseUrl : ref;

/** Keeps the database password out of anything printed. */
function redact(text) {
  if (!databaseUrl) return text;
  const { password } = new URL(databaseUrl);
  return [databaseUrl, password, decodeURIComponent(password)]
    .filter(Boolean)
    .reduce((clean, secret) => clean.replaceAll(secret, "***"), text);
}

function supabase(...args) {
  // Started without a shell, so characters in the password are never interpreted.
  const result = spawnSync(
    process.execPath,
    ["node_modules/supabase/dist/supabase.js", ...args, `--remote=${remote}`],
    { stdio: ["inherit", "pipe", "pipe"], encoding: "utf8" },
  );
  process.stderr.write(redact(result.stderr ?? ""));
  if (result.status !== 0) stop(redact(result.stdout ?? ""));
  return result.stdout;
}

console.error(`Project: ${target} (${ref})`);
// The development project applies at once. The live one only shows what would
// change, unless --yes is added after the owner has agreed.
const confirmed = target === "dev" || process.argv.includes("--yes");
if (command === "push") {
  console.log(redact(supabase("db", "push", confirmed ? "--yes" : "--dry-run")));
}
if (command === "config") {
  console.log(confirmed ? supabase("config", "push", "--yes") : supabase("config", "diff"));
}
if (command === "types") {
  const types = supabase("gen", "types", "--lang=typescript", "--schema=api");
  if (!types.includes("export type Database")) stop("No types were returned.");
  writeFileSync("apps/staff/lib/database.types.ts", types);
  console.error("wrote apps/staff/lib/database.types.ts");
}
