// Connections to the development project. Never point these at the live one.
import { existsSync } from "node:fs";
import { createClient } from "@supabase/supabase-js";
import postgres from "postgres";
import type { Database } from "../../apps/staff/lib/database.types";

if (existsSync(".env")) process.loadEnvFile(".env");

function required(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`Set ${name} in .env. See .env.example.`);
  return value;
}

export const url = required("SUPABASE_URL");
const key = required("SUPABASE_PUBLISHABLE_KEY");
export const databaseUrl = required("DEV_DATABASE_URL");
const live = process.env.SUPABASE_LIVE_REF;

const ref = new URL(url).hostname.split(".")[0];
if (live && (ref === live || databaseUrl.includes(live))) {
  throw new Error("Tests must not run against the live project.");
}
if (!databaseUrl.includes(ref)) {
  throw new Error("SUPABASE_URL and DEV_DATABASE_URL are different projects.");
}

export const sql = postgres(databaseUrl, { max: 1, connect_timeout: 45, ssl: "require" });

/** A separate visitor each time, like a new browser. */
export function newVisitor() {
  return createClient<Database, "api">(url, key, {
    db: { schema: "api" },
    auth: { persistSession: false, autoRefreshToken: false },
  });
}
