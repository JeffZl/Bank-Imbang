// Runs the device test on a connected Android phone or emulator, switches its
// airplane mode when the test asks, and removes the test's sandbox afterwards.
import { execFileSync, spawn } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import postgres from "postgres";

if (existsSync(".env")) process.loadEnvFile(".env");
const { DEV_DATABASE_URL: url, SUPABASE_LIVE_REF: live } = process.env;
if (!url) throw new Error("Set DEV_DATABASE_URL in .env. See .env.example.");
if (live && url.includes(live)) throw new Error("DEV_DATABASE_URL points at the live project.");

const properties = readFileSync("apps/mobile/android/local.properties", "utf8");
const sdk =
  /^sdk\.dir=(.+)$/m.exec(properties)?.[1].trim().replaceAll("\\\\", "\\").replaceAll("\\:", ":") ??
  process.env.ANDROID_HOME;
const adbPath = sdk ? `${sdk}/platform-tools/adb` : "adb";
const adb = (...args) => execFileSync(adbPath, args, { encoding: "utf8" });

const device = /^(\S+)\tdevice$/m.exec(adb("devices"))?.[1];
if (!device) throw new Error("Connect an Android phone or start an emulator first.");
const airplane = (on) =>
  adb("-s", device, "shell", "cmd", "connectivity", "airplane-mode", on ? "enable" : "disable");

const users = [];
const test = spawn(
  `flutter test integration_test -d ${device} --dart-define-from-file=.env`,
  { cwd: "apps/mobile", shell: true },
);
let pending = "";
test.stdout.on("data", (data) => {
  process.stdout.write(data);
  const lines = (pending + data).split("\n");
  pending = lines.pop();
  for (const line of lines) {
    const request = /HOST: (offline|online|user (\S+))/.exec(line);
    if (request?.[2]) users.push(request[2]);
    else if (request) airplane(request[1] === "offline");
  }
});
test.stderr.pipe(process.stderr);
const code = await new Promise((resolve) => test.on("close", resolve));
airplane(false);

if (users.length > 0) {
  const sql = postgres(url, { max: 1, connect_timeout: 45, ssl: "require" });
  for (const user of users) {
    const banks = await sql`select bank_id from core.sessions where user_id = ${user}`;
    for (const { bank_id } of banks) {
      const sent = await sql`
        select amount::text, status from core.transfers
        where bank_id = ${bank_id} and request_key like 'app:%' order by id`;
      console.log("In the bank:", sent.map((t) => `Rp${t.amount} ${t.status}`).join(", "));
      await sql`select core.delete_bank(${bank_id})`;
    }
    await sql`delete from auth.users where id = ${user} and is_anonymous`;
  }
  await sql.end();
}
process.exit(code ?? 1);
