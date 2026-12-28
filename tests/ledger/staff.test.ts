import type { SupabaseClient } from "@supabase/supabase-js";
import { afterAll, beforeAll, expect, test } from "vitest";
import type { Database } from "../../apps/staff/lib/database.types";
import { newVisitor, sql } from "./project";

// One sandbox used by two devices through the real API: the staff website, which
// changes roles, and Budi's phone.
type Client = SupabaseClient<Database, "api">;
type Reply = { code: string; [key: string]: any };
type Role = "customer_service" | "teller" | "supervisor" | "fraud_officer" | "loan_officer" | "finance" | "operations" | "auditor";

const users: string[] = [];
const ids = {} as Record<Role, number>;
let staff: Client;
let phone: Client;
let bank: string;
let budi: { id: number; number: string; customer: number };
let sari: string;

async function signIn(): Promise<Client> {
  const client = newVisitor();
  const { data, error } = await client.auth.signInAnonymously();
  if (error || !data.user) throw error ?? new Error("no user");
  users.push(data.user.id);
  return client;
}
async function api(client: Client, name: string, args: object = {}): Promise<Reply> {
  const { data, error } = await client.rpc(name as "home", args as never);
  if (error) throw new Error(`${name}: ${error.message}`);
  return data as unknown as Reply;
}
const key = () => crypto.randomUUID();
const as = (role: Role) => api(staff, "choose_person", { p_kind: "staff", p_id: ids[role] });
const counter = (kind: string, number: string, amount: number, to: string | null = null, k = key()) =>
  api(staff, "counter", { p_key: k, p_kind: kind, p_number: number, p_to_number: to, p_amount: amount });
const send = (amount: number) =>
  api(phone, "request_transfer", { p_key: key(), p_from: budi.id, p_to_number: sari, p_amount: amount, p_note: "", p_pin: "123456" });
const decide = (id: number, approve = true, reason: string | null = null) =>
  api(staff, "decide_request", { p_id: id, p_approve: approve, p_reason: reason });
const newest = async () => (await api(staff, "approvals", { p_waiting: true })).items[0];
const available = async () => (await api(phone, "home")).available as number;
async function failingChecks() {
  return sql.begin(async (tx) => {
    await tx`select set_config('app.bank_id', ${bank}, true)`;
    return (await tx`select check_key from core.check_books() where not ok`).map((row) => row.check_key);
  });
}

beforeAll(async () => {
  staff = await signIn();
  phone = await signIn();
  await api(staff, "start_sandbox");
  const { demoCode } = await api(staff, "create_demo_code");
  await api(phone, "join_sandbox", { p_demo_code: demoCode });
  const state = await api(staff, "session_state");
  for (const member of state.staff) ids[member.role as Role] = member.id;
  await api(phone, "choose_person", { p_kind: "customer", p_id: state.customers[0].id });
  const [account] = (await api(phone, "home")).accounts;
  budi = { id: account.id, number: account.number, customer: state.customers[0].id };
  [{ bank_id: bank }] = await sql`select bank_id from core.sessions where user_id = ${users[0]}`;
  [{ number: sari }] = await sql`select number from core.accounts where bank_id = ${bank} and customer_id = ${state.customers[1].id}`;
});
afterAll(async () => {
  for (const { bank_id } of await sql`select distinct bank_id from core.sessions where user_id in ${sql(users)}`) {
    await sql`select core.delete_bank(${bank_id})`;
  }
  await sql`delete from auth.users where id in ${sql(users)} and is_anonymous`;
  await sql.end();
});

test("each role can use exactly its own functions", async () => {
  const customers: Role[] = ["customer_service", "teller", "supervisor", "fraud_officer", "loan_officer", "auditor"];
  // Arguments that are refused later, so an allowed role changes nothing.
  const rules: [string, object, Role[]][] = [
    ["search_customers", {}, customers],
    ["customer", { p_id: 0 }, customers],
    ["customer_activity", { p_id: 0 }, customers],
    ["register_customer", { p_seed: 1, p_product: "none" }, ["customer_service"]],
    ["open_account", { p_key: key(), p_customer: 0, p_product: "savings" }, ["customer_service"]],
    ["cash", {}, ["teller", "supervisor", "auditor"]],
    ["find_account", { p_number: "1" }, ["teller"]],
    ["review_counter", { p_kind: "cash_deposit", p_number: "1", p_to_number: null, p_amount: 0 }, ["teller"]],
    ["counter", { p_key: key(), p_kind: "cash_deposit", p_number: "1", p_to_number: null, p_amount: 0 }, ["teller"]],
    ["request_vault_transfer", { p_key: key(), p_direction: "return", p_amount: 0 }, ["teller"]],
    ["review_count", { p_notes: { "3": 1 } }, ["teller"]],
    ["close_drawer", { p_key: key(), p_notes: { "3": 1 } }, ["teller"]],
    ["approvals", { p_waiting: true }, ["teller", "supervisor", "finance", "auditor"]],
    ["decide_request", { p_id: 0, p_approve: true }, ["supervisor"]],
    ["trial_balance", {}, ["finance", "auditor"]],
    ["journals", {}, ["finance", "auditor"]],
    ["ledger_entries", { p_account: "1010" }, ["finance", "auditor"]],
    ["journal", { p_id: "0" }, [...customers, "finance"]],
    ["request_reversal", { p_key: key(), p_journal: 0, p_reason: "x" }, ["finance"]],
    ["settle_request", { p_key: key() }, ["teller", "finance"]],
    ["home", {}, []],
  ];
  for (const role of Object.keys(ids) as Role[]) {
    await as(role);
    const answers = await Promise.all(rules.map(([name, args]) => api(staff, name, args)));
    const allowed = rules.filter((_, i) => !["not_allowed", "no_person"].includes(answers[i].code)).map(([name]) => name);
    expect(allowed, role).toEqual(rules.filter(([, , roles]) => roles.includes(role)).map(([name]) => name));
  }
  // The phone is a customer, so nothing meant for staff opens.
  const refused = await Promise.all(rules.slice(0, -1).map(([name, args]) => api(phone, name, args)));
  expect(new Set(refused.map((r) => r.code))).toEqual(new Set(["not_allowed"]));
});

test("a large transfer waits, is approved once, and reaches the slip", async () => {
  const before = await available();
  const sent = await send(50_000_000);
  expect(sent.code).toBe("held");
  await as("teller");
  expect(await decide(1)).toEqual({ code: "not_allowed" });
  await as("supervisor");
  const request = await newest();
  expect(request).toMatchObject({ kind: "transfer", amount: 50_000_000, from: { name: "Budi Santoso" }, to: { name: "Sari Wijaya" } });
  // Two clicks at the same time, or two supervisors' screens.
  const [first, second] = await Promise.all([decide(request.id), decide(request.id)]);
  expect(first).toMatchObject({ code: "ok", status: "approved" });
  expect(second).toEqual(first);
  expect(await decide(request.id, false, "x")).toEqual({ code: "already_decided", status: "approved" });
  expect(await available()).toBe(before - 50_000_000);

  const slip = await api(staff, "journal", { p_id: `t${sent.transferId}` });
  expect(slip).toMatchObject({
    id: first.journalId, total: 50_000_000, totalDebit: 50_000_000, totalCredit: 50_000_000,
    by: { name: "Budi Santoso" }, approvedBy: { role: "supervisor" },
    debit: [{ name: "Budi Santoso" }], credit: [{ name: "Sari Wijaya" }],
  });
  const { items } = await api(phone, "read_notifications");
  expect(items[0]).toMatchObject({ kind: "transfer_approved", data: { name: "Sari Wijaya", amount: 50_000_000 } });
});

test("a rejection needs a reason, returns the money, and keeps the note from the customer", async () => {
  const before = await available();
  const sent = await send(25_000_000);
  expect(await available()).toBe(before - 25_000_000);
  await as("supervisor");
  const { id } = await newest();
  expect(await decide(id, false, "  ")).toEqual({ code: "reason_required" });
  expect(await decide(id, false, "Mencurigakan")).toMatchObject({ code: "ok", status: "rejected" });
  expect(await available()).toBe(before);
  const seen = [await api(phone, "slip", { p_id: `t${sent.transferId}` }), await api(phone, "read_notifications")];
  expect(seen[0].slip.status).toBe("rejected");
  expect(seen[1].items[0].kind).toBe("transfer_rejected");
  expect(JSON.stringify(seen)).not.toContain("Mencurigakan");
});

test("an approval that the rules no longer allow is refused and releases the hold", async () => {
  const before = await available();
  await as("supervisor");
  const spoil: [string, () => Promise<unknown>, () => Promise<unknown>][] = [
    ["account_not_active",
      () => sql`update core.accounts set status = 'frozen' where bank_id = ${bank} and id = ${budi.id}`,
      () => sql`update core.accounts set status = 'active' where bank_id = ${bank} and id = ${budi.id}`],
    ["daily_limit",
      () => sql`update core.limits set max_daily = 60000000 where bank_id = ${bank} and transfer_kind = 'internal'`,
      () => sql`update core.limits set max_daily = 100000000 where bank_id = ${bank} and transfer_kind = 'internal'`],
  ];
  for (const [reason, change, restore] of spoil) {
    expect((await send(25_000_000)).code).toBe("held");
    const { id } = await newest();
    await change();
    expect(await decide(id), reason).toMatchObject({ code: "ok", status: "failed", reason });
    await restore();
    expect(await available(), reason).toBe(before);
  }
  const [{ open }] = await sql`select count(*)::int as open from core.holds where bank_id = ${bank} and account_id = ${budi.id} and status = 'active'`;
  expect(open).toBe(0);
  expect(await failingChecks()).toEqual([]);
});

test("cash at the counter: small amounts post, large ones wait, and a lost answer is settled", async () => {
  await as("teller");
  const start = (await api(staff, "cash")).drawer.cash;
  const k = key();
  const deposit = await counter("cash_deposit", budi.number, 500_000, null, k);
  expect(deposit.code).toBe("ok");
  expect(await counter("cash_deposit", budi.number, 500_000, null, k)).toEqual(deposit);
  expect(await api(staff, "settle_request", { p_key: k })).toEqual(deposit);
  const lost = key();
  expect(await api(staff, "settle_request", { p_key: lost })).toEqual({ code: "not_sent" });
  expect(await counter("cash_deposit", budi.number, 500_000, null, lost)).toEqual({ code: "not_sent" });
  expect((await counter("cash_deposit", budi.number, 1_050)).code).toBe("not_cash_amount");
  expect((await counter("cash_withdrawal", budi.number, 900_000_000)).code).toBe("drawer_short");

  // Exactly Rp25 million needs approval. A deposit has not moved money yet.
  const before = await available();
  expect((await counter("cash_deposit", budi.number, 25_000_000)).code).toBe("held");
  expect(await available()).toBe(before);
  expect((await counter("cash_withdrawal", budi.number, 25_000_000)).code).toBe("held");
  expect(await available()).toBe(before - 25_000_000);
  expect((await api(staff, "cash")).drawer.cash).toBe(start + 500_000);
  expect((await api(staff, "close_drawer", { p_key: key(), p_notes: {} })).code).toBe("requests_waiting");
  await as("supervisor");
  for (const kind of ["cash_withdrawal", "cash_deposit"]) {
    const request = await newest();
    expect(request.kind).toBe(kind);
    expect((await decide(request.id)).status).toBe("approved");
  }
  expect(await available()).toBe(before);
  expect(await failingChecks()).toEqual([]);
});

test("a reversal is requested by finance, approved once, and tells both customers", async () => {
  const before = await available();
  const sent = await send(1_000_000);
  await as("finance");
  const slip = await api(staff, "journal", { p_id: `t${sent.transferId}` });
  expect(slip.reversal).toBe("ok");
  const ask = (reason: string) => api(staff, "request_reversal", { p_key: key(), p_journal: slip.id, p_reason: reason });
  expect((await ask(" ")).code).toBe("reason_required");
  expect((await ask("Salah kirim")).code).toBe("held");
  expect((await ask("Salah kirim")).code).toBe("already_requested");
  await as("supervisor");
  expect((await decide((await newest()).id)).status).toBe("approved");
  expect(await available()).toBe(before);
  await as("finance");
  expect(await api(staff, "journal", { p_id: String(slip.id) })).toMatchObject({ status: "reversed", reversal: "already_reversed" });
  expect((await api(phone, "read_notifications")).items[0]).toMatchObject({ kind: "transfer_returned", data: { direction: "in" } });
});

test("a drawer closes at zero, with any difference posted and approved", async () => {
  await as("teller");
  const { cash } = (await api(staff, "cash")).drawer;
  const notes = (amount: number) => ({ "100000": Math.floor(amount / 100_000), "5000": (amount % 100_000) / 5_000 });
  const short = notes(cash - 20_000);
  expect(await api(staff, "review_count", { p_notes: short })).toMatchObject({ expected: cash, difference: -20_000 });
  expect((await api(staff, "close_drawer", { p_key: key(), p_notes: { "75000": 1 } })).code).toBe("invalid_count");
  expect((await api(staff, "close_drawer", { p_key: key(), p_notes: short })).code).toBe("held");
  expect((await counter("cash_deposit", budi.number, 10_000)).code).toBe("drawer_counting");

  await as("supervisor");
  expect((await decide((await newest()).id, false, "Hitung ulang")).status).toBe("rejected");
  await as("teller");
  expect((await counter("cash_deposit", budi.number, 10_000)).code).toBe("ok");
  expect((await api(staff, "close_drawer", { p_key: key(), p_notes: notes(cash - 10_000) })).code).toBe("held");
  await as("supervisor");
  const closed = await decide((await newest()).id);
  expect(await api(staff, "journal", { p_id: String(closed.journalId) })).toMatchObject({
    debit: [{ key: "vault_cash", amount: cash - 10_000 }, { key: "cash_shortages", amount: 20_000 }],
    credit: [{ key: "teller_cash", amount: cash + 10_000 }],
  });

  await as("teller");
  expect((await counter("cash_deposit", budi.number, 10_000)).code).toBe("no_drawer");
  const open = () => api(staff, "request_vault_transfer", { p_key: key(), p_direction: "open", p_amount: 300_000_000 });
  expect((await open()).code).toBe("held");
  expect((await open()).code).toBe("already_requested");
  await as("supervisor");
  expect((await decide((await newest()).id)).status).toBe("approved");
  await as("teller");
  expect((await api(staff, "cash")).drawer).toMatchObject({ status: "open", cash: 300_000_000 });
  // Nothing changed hands, so it closes without a supervisor.
  expect((await api(staff, "close_drawer", { p_key: key(), p_notes: { "100000": 3_000 } })).code).toBe("ok");
  expect(await failingChecks()).toEqual([]);
});

test("a new customer has an invented identity and can use the app, and each view is recorded", async () => {
  await as("customer_service");
  const identity = await api(staff, "new_identity", { p_seed: 4711 });
  expect(identity.nationalId).toMatch(/^00\d{14}$/);
  const created = await api(staff, "register_customer", { p_seed: 4711, p_product: "savings" });
  expect(await api(staff, "register_customer", { p_seed: 4711, p_product: "savings" })).toEqual(created);
  const k = key();
  const open = () => api(staff, "open_account", { p_key: k, p_customer: created.customerId, p_product: "current" });
  expect(await open()).toEqual(await open());
  const page = await api(staff, "customer", { p_id: created.customerId });
  expect(page).toMatchObject({ name: identity.name, nationalId: identity.nationalId, playable: true });
  expect(page.accounts.map((a: Reply) => [a.product, a.ledger])).toEqual([["savings", 0], ["current", 0]]);
  expect(page.history.map((h: Reply) => h.action)).toEqual(["account.opened", "account.opened", "customer.registered"]);
  await as("auditor");
  expect((await api(staff, "customer", { p_id: created.customerId })).nationalId).toMatch(/^00•+\d{4}$/);
  const views = await sql`select actor from core.audit_logs where bank_id = ${bank} and action = 'customer.viewed'
    and target = ${`customer:${created.customerId}`} order by id`;
  expect(views.map((v) => v.actor)).toEqual([`staff:${ids.customer_service}`, `staff:${ids.auditor}`]);

  expect((await api(phone, "open_own_account", { p_seed: 4712 })).code).toBe("ok");
  expect(await api(phone, "home")).toMatchObject({ code: "ok", available: 0 });
  expect((await api(phone, "check_pin", { p_pin: "123456" })).code).toBe("ok");
  await api(phone, "choose_person", { p_kind: "customer", p_id: budi.customer });
});

test("the trial balance and every account's entries agree", async () => {
  await as("finance");
  const trial = await api(staff, "trial_balance");
  expect(trial.totalDebit).toBe(trial.totalCredit);
  for (const code of ["1010", "2010", "5020"]) {
    const row = trial.accounts.find((a: Reply) => a.code === code);
    const { balance, entries } = await api(staff, "ledger_entries", { p_account: code });
    expect(balance, code).toBe(row.debit + row.credit);
    expect(entries[0].balance, code).toBe(balance);
  }
  const mine = await api(staff, "ledger_entries", { p_account: budi.number });
  expect(mine.balance).toBe((await api(phone, "home")).accounts[0].ledger);
  const past = await api(staff, "trial_balance", { p_date: trial.firstDate });
  expect(past.totalDebit).toBe(past.totalCredit);
  expect(past.totalDebit).toBeLessThan(trial.totalDebit);
});

test("live updates reach the right role, and nobody else", async () => {
  await as("supervisor");
  const { channel } = await api(staff, "session_state");
  const listen = async (client: Client, topic: string) => {
    await client.realtime.setAuth();
    const got: Reply[] = [];
    for (let attempt = 0; attempt < 4; attempt++) {
      const status = await new Promise<string>((resolve) => {
        const c = client.channel(topic, { config: { private: true } });
        c.on("broadcast", { event: "request" }, ({ payload }) => got.push(payload)).subscribe((s) => {
          if (s !== "CLOSED") resolve(s);
        });
      });
      if (status === "SUBSCRIBED") return { got, joined: true };
      await client.removeAllChannels();
    }
    return { got, joined: false };
  };
  const live = await listen(staff, channel);
  expect(live.joined).toBe(true);
  expect((await listen(phone, channel)).joined).toBe(false);
  const started = performance.now();
  expect((await send(25_000_000)).code).toBe("held");
  while (live.got.length === 0 && performance.now() - started < 10_000) await new Promise((r) => setTimeout(r, 25));
  console.log(`staff heard about it ${Math.round(performance.now() - started)}ms after the phone sent it`);
  expect(live.got).toEqual([expect.objectContaining({ requestId: expect.any(Number), status: "pending" })]);
  await staff.removeAllChannels();
});
