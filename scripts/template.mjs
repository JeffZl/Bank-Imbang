// Rebuilds the template bank that sandboxes are copied from.
// Usage: node scripts/template.mjs   (development project only)
import { existsSync, readFileSync } from "node:fs";
import postgres from "postgres";

if (existsSync(".env")) process.loadEnvFile(".env");
const { DEV_DATABASE_URL: url, SUPABASE_LIVE_REF: live } = process.env;
if (!url) throw new Error("Set DEV_DATABASE_URL in .env. See .env.example.");
if (live && url.includes(live)) throw new Error("DEV_DATABASE_URL points at the live project.");

const script = readFileSync("scripts/demo-template.sql", "utf8");
const sql = postgres(url, { max: 1, connect_timeout: 45, ssl: "require" });
try {
  const started = performance.now();
  // One transaction: visitors keep the old template until the new one balances.
  await sql.begin(async (tx) => {
    await tx`set local statement_timeout = '110s'`;
    await tx.unsafe(script);
  });
  // Built again just after midnight in Jakarta, so the ends of the months in its
  // history are real ones. If a night is missed, copies move the dates instead.
  await sql`select cron.schedule('rebuild-template', '5 17 * * *', ${"set statement_timeout = '300s';\n" + script})`;
  const [count] = await sql`
    select (select count(*)::int from core.customers where bank_id = b.id) as customers,
      (select count(*)::int from core.journals where bank_id = b.id) as journals
    from core.banks as b where kind = 'template'`;
  const seconds = ((performance.now() - started) / 1000).toFixed(1);
  console.log(`Template ready: ${count.customers} customers, ${count.journals} journals (${seconds}s)`);
} finally {
  await sql.end();
}
