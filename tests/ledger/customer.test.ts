import type { SupabaseClient } from "@supabase/supabase-js";
import { afterAll, beforeAll, beforeEach, expect, test } from "vitest";
import type { Database } from "../../apps/staff/lib/database.types";
import { newVisitor, sql } from "./project";

// One sandbox used through the real API, as the app does. "Budi" and "Sari" are
// two devices in the same bank.
type Client = SupabaseClient<Database, "api">;
type Reply = {
  code: string;
  available?: number;
  attemptsLeft?: number;
  transferId?: number;
  slip?: { status: string; reference: string | null; id: string };
  [key: string]: any;
};

const PIN = "123456";
let budi: Client;
let sari: Client;
let stranger: Client;
let bank: string;
let from: number;
let to: string;
const users: string[] = [];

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

const send = (client: Client, key: string, amount: number, pin = PIN) =>
  api(client, "request_transfer", { p_key: key, p_from: from, p_to_number: to, p_amount: amount, p_note: "uji", p_pin: pin });
const available = async () => (await api(budi, "home")).available!;
const newKey = () => crypto.randomUUID();

beforeAll(async () => {
  [budi, sari, stranger] = await Promise.all([signIn(), signIn(), signIn()]);
  await api(budi, "start_sandbox");
  const { demoCode } = await api(budi, "create_demo_code");
  await api(sari, "join_sandbox", { p_demo_code: demoCode });
  const { customers } = await api(budi, "session_state");
  await api(budi, "choose_person", { p_kind: "customer", p_id: customers[0].id });
  await api(sari, "choose_person", { p_kind: "customer", p_id: customers[1].id });
  from = (await api(budi, "home")).accounts[0].id;
  to = (await api(sari, "home")).accounts[0].number;
  // Not users[0]: the three sign-ins finish in any order.
  const { data } = await budi.auth.getSession();
  [{ bank_id: bank }] = await sql`select bank_id from core.sessions where user_id = ${data.session!.user.id}`;
});
beforeEach(async () => {
  await sql`update core.pins set wrong_attempts = 0, locked_until = null where bank_id = ${bank}`;
});
afterAll(async () => {
  for (const { bank_id } of await sql`select distinct bank_id from core.sessions where user_id in ${sql(users)}`) {
    await sql`select core.delete_bank(${bank_id})`;
  }
  await sql`delete from auth.users where id in ${sql(users)} and is_anonymous`;
  await sql.end();
});

test("a visitor without a sandbox or a person gets a code, not data", async () => {
  expect(await api(stranger, "home")).toEqual({ code: "no_sandbox" });
  expect(await send(stranger, newKey(), 1_000)).toEqual({ code: "no_sandbox" });
});

test("the first screen of a brand-new sandbox is fast", async () => {
  // Without fresh statistics for the new bank, this took six seconds.
  const visitor = await signIn();
  await api(visitor, "start_sandbox");
  const { customers } = await api(visitor, "session_state");
  await api(visitor, "choose_person", { p_kind: "customer", p_id: customers[0].id });
  const started = performance.now();
  expect((await api(visitor, "home")).code).toBe("ok");
  expect((await api(visitor, "activity")).code).toBe("ok");
  expect(performance.now() - started).toBeLessThan(3_000);
});

test("a transfer moves money once, tells the recipient, and repeats its first answer", async () => {
  const before = await available();
  const key = newKey();
  const first = await send(budi, key, 150_000);
  expect(first).toMatchObject({ code: "ok", slip: { status: "completed" } });
  // The repeat needs no PIN: it only reads the first answer.
  expect(await send(budi, key, 150_000, "")).toEqual(first);
  expect(await available()).toBe(before - 150_000);
  // The same key for something else is refused.
  expect((await send(budi, key, 160_000)).code).toBe("key_reused");

  const { items } = await api(sari, "read_notifications");
  expect(items[0]).toMatchObject({
    kind: "transfer_received", unread: true, slip: first.slip!.id, data: { name: "Budi Santoso", amount: 150_000 },
  });
  expect((await api(sari, "home")).unread).toBe(0);
});

test("a settled request can never move money later", async () => {
  const before = await available();
  const key = newKey();
  expect(await api(budi, "settle_transfer", { p_key: key })).toEqual({ code: "not_sent" });
  expect(await send(budi, key, 100_000)).toEqual({ code: "not_sent" });
  expect(await available()).toBe(before);
});

test("sending and settling at the same time always agree", async () => {
  const before = await available();
  const rounds = await Promise.all(
    Array.from({ length: 12 }, async (_, i) => {
      const key = newKey();
      const [sent, settled] = await Promise.all([
        send(budi, key, 1_000),
        new Promise((resolve) => setTimeout(resolve, i * 12)).then(() => api(budi, "settle_transfer", { p_key: key })),
      ]);
      return { sent, settled };
    }),
  );
  for (const { sent, settled } of rounds) expect(settled).toEqual(sent);
  const moved = rounds.filter((r) => r.sent.code === "ok").length;
  console.log(`${moved} of ${rounds.length} arrived before being settled`);
  expect(await available()).toBe(before - moved * 1_000);
});

test("a wrong PIN does not use up the key, and three lock money actions", async () => {
  const key = newKey();
  expect(await send(budi, key, 5_000, "000000")).toEqual({ code: "wrong_pin", attemptsLeft: 2 });
  expect((await send(budi, key, 5_000)).code).toBe("ok");
  // The right PIN cleared the counter. Guessing in parallel does not help.
  const guesses = await Promise.all(["1", "2", "3", "4", "5"].map((pin) => api(budi, "check_pin", { p_pin: pin })));
  expect(guesses.map((g) => g.code).sort()).toEqual([...Array(3).fill("pin_locked"), "wrong_pin", "wrong_pin"]);
  expect((await send(budi, newKey(), 5_000)).code).toBe("pin_locked");
  // Another person's PIN still works.
  expect((await api(sari, "check_pin", { p_pin: PIN })).code).toBe("ok");
  // After 15 minutes the count starts again.
  await sql`update core.pins set locked_until = now() - interval '1 second' where bank_id = ${bank}`;
  expect(await api(budi, "check_pin", { p_pin: "000000" })).toEqual({ code: "wrong_pin", attemptsLeft: 2 });
});

test("a fingerprint key opens the app on its own device only, until the PIN changes", async () => {
  const turnedOn = async (client: Client) => (await api(client, "session_state")).person.quickUnlock;
  const open = async (client: Client, unlockKey: string) => (await api(client, "quick_unlock", { p_key: unlockKey })).code;
  expect(await turnedOn(budi)).toBe(false);
  expect(await api(budi, "enable_quick_unlock", { p_pin: "000000" })).toEqual({ code: "wrong_pin", attemptsLeft: 2 });
  const { code, key: unlockKey } = await api(budi, "enable_quick_unlock", { p_pin: PIN });
  expect([code, await turnedOn(budi), await open(budi, unlockKey)]).toEqual(["ok", true, "ok"]);
  expect(unlockKey).toMatch(/^[0-9a-f]{64}$/);
  // The bank keeps only a hash, and never writes the key down.
  const [{ kept }] = await sql`select (select count(*) from core.devices where bank_id = ${bank} and unlock_hash = ${unlockKey})
    + (select count(*) from core.audit_logs as l where l.bank_id = ${bank} and to_jsonb(l)::text like ${"%" + unlockKey + "%"}) as kept`;
  expect(Number(kept)).toBe(0);

  // Not another person's, not a second device of the same person, and not a guess.
  expect(await open(sari, unlockKey)).toBe("quick_unlock_off");
  expect(await open(budi, "0".repeat(64))).toBe("quick_unlock_off");
  const { customers, person } = await api(sari, "session_state");
  await api(sari, "choose_person", { p_kind: "customer", p_id: customers[0].id });
  expect([await turnedOn(sari), await open(sari, unlockKey)]).toEqual([false, "quick_unlock_off"]);
  await api(sari, "choose_person", { p_kind: "customer", p_id: person.id });

  // It is no PIN: money still asks for one. A locked PIN locks this too.
  expect((await send(budi, newKey(), 1_000, unlockKey)).code).toBe("wrong_pin");
  await sql`update core.pins set locked_until = now() + interval '1 minute' where bank_id = ${bank}`;
  expect(await open(budi, unlockKey)).toBe("pin_locked");
  await sql`update core.pins set wrong_attempts = 0, locked_until = null where bank_id = ${bank}`;

  // A new PIN ends it, and so does turning it off.
  await api(budi, "change_pin", { p_old: PIN, p_new: "654321" });
  expect([await turnedOn(budi), await open(budi, unlockKey)]).toEqual([false, "quick_unlock_off"]);
  await api(budi, "change_pin", { p_old: "654321", p_new: PIN });
  const again = await api(budi, "enable_quick_unlock", { p_pin: PIN });
  expect(await open(budi, again.key)).toBe("ok");
  expect((await api(budi, "disable_quick_unlock")).code).toBe("ok");
  expect([await turnedOn(budi), await open(budi, again.key)]).toEqual([false, "quick_unlock_off"]);
  // A changed PIN is watched by the fraud rules, which the next tests do not expect.
  await sql`update core.pins set changed_at = null where bank_id = ${bank}`;
});

test("the spending of a month is the same as in the ledger", async () => {
  const first = await api(budi, "spending");
  expect(first).toMatchObject({ code: "ok", running: true, month: first.months[0] });
  expect(first.months.length).toBeGreaterThan(2);
  const month = first.months[1];
  const spent = await api(budi, "spending", { p_month: month });
  expect(first.before).toBe(spent.total);
  expect(spent.running).toBe(false);
  expect(spent.groups.map((g: Reply) => g.kind)).toEqual(expect.arrayContaining(["transfers", "loans", "cash", "fees"]));
  const sums = spent.groups.map((g: Reply) => g.items.reduce((sum: number, item: Reply) => sum + item.amount, 0));
  expect(sums).toEqual(spent.groups.map((g: Reply) => g.amount));
  expect(sums.reduce((a: number, b: number) => a + b)).toBe(spent.total);
  // Nothing in the template's older months came back or stayed with Budi.
  const [{ total }] = await sql`select sum(l.amount)::float8 as total from core.accounts as a
    join core.journal_lines as l on l.bank_id = a.bank_id and l.account_id = a.id and l.side = 'debit'
    join core.journals as j on j.bank_id = l.bank_id and j.id = l.journal_id
      and j.kind in ('transfer', 'transfer_out', 'cash_withdrawal', 'loan_payment', 'account_fee', 'bill_payment', 'card_purchase')
    join core.sessions as s on s.bank_id = a.bank_id and s.customer_id = a.customer_id
    where a.bank_id = ${bank} and a.id in (select id from core.accounts where bank_id = ${bank} and customer_id = (
      select customer_id from core.accounts where bank_id = ${bank} and id = ${from}))
      and date_trunc('month', l.business_date::timestamp) = ${month}::timestamp`;
  expect(total).toBe(spent.total);
  for (const p_month of ["2020-01-01", "2090-01-01"]) expect((await api(budi, "spending", { p_month })).code).toBe("month_not_found");
});

test("a large transfer waits on hold and gives the money back when nobody decides", async () => {
  const before = await available();
  const sent = await send(budi, newKey(), 25_000_000);
  expect(sent).toMatchObject({ code: "held", slip: { status: "held", reference: null } });
  expect(await available()).toBe(before - 25_000_000);
  // The recipient does not see a transfer that has not happened.
  expect((await api(sari, "slip", { p_id: sent.slip!.id })).code).toBe("not_found");

  await sql`update core.approval_requests set expires_at = now() where bank_id = ${bank} and transfer_id = ${sent.transferId!}`;
  await sql`select core.expire_approvals()`;
  expect(await available()).toBe(before);
  expect((await api(budi, "slip", { p_id: sent.slip!.id })).slip!.status).toBe("expired");
  expect((await api(budi, "read_notifications")).items[0]).toMatchObject({ kind: "transfer_expired" });
});

test("the review screen and the transfer agree", async () => {
  const left = (await api(budi, "transfer_options")).dailyLeft;
  for (const amount of [0, 10_000, 24_999_999, 25_000_000, left + 1]) {
    const args = { p_from: from, p_to_number: to, p_amount: amount };
    const review = await api(budi, "review_transfer", args);
    const sent = await send(budi, newKey(), amount);
    const expected = review.code === "ok" ? (review.review ? "held" : "ok") : review.code;
    expect(sent.code, String(amount)).toBe(expected);
    if (review.code === "ok") expect(review).toMatchObject({ fee: 0, total: amount, name: "Sari Wijaya" });
  }
});

test("nobody can send from, or look into, someone else's account", async () => {
  expect((await send(sari, newKey(), 1_000)).code).toBe("account_not_found");
  const others = await sql`
    select 't' || t.id as id from core.transfers as t
    where t.bank_id = ${bank} and not exists (
      select 1 from core.accounts as a join core.customers as c on c.bank_id = a.bank_id and c.id = a.customer_id
      where a.bank_id = t.bank_id and a.id in (t.from_account_id, t.to_account_id) and c.playable) limit 3`;
  for (const { id } of others) expect((await api(budi, "slip", { p_id: id })).code).toBe("not_found");
  for (const id of ["", "t", "x1", "t99999999999999999999", "j-1"]) {
    expect((await api(budi, "slip", { p_id: id })).code, id).toBe("not_found");
  }
});

test("activity pages join up without gaps or repeats, and filters work", async () => {
  const seen: Reply[] = [];
  let next: { at: string; id: string } | null = null;
  do {
    const page: Reply = await api(budi, "activity", next ? { p_before_at: next.at, p_before_id: next.id } : {});
    seen.push(...page.items);
    next = page.next;
  } while (next);
  expect(new Set(seen.map((i) => i.id)).size).toBe(seen.length);
  // One entry per ledger line, plus transfers that never reached the ledger.
  const [{ count }] = await sql`
    select (select count(*) from core.journal_lines where bank_id = ${bank} and account_id = ${from})::int
      + (select count(*) from core.transfers where bank_id = ${bank} and from_account_id = ${from} and journal_id is null)::int as count`;
  expect(seen.length).toBe(count);
  const times = seen.map((i) => i.at as unknown as string);
  expect(times).toEqual([...times].sort().reverse());

  const found = await api(budi, "activity", { p_search: "SARI WI", p_direction: "out" });
  expect(found.items.length).toBeGreaterThan(0);
  for (const item of found.items) expect(item).toMatchObject({ party: "Sari Wijaya", direction: "out" });
  // Text is matched as it is. A wildcard finds nothing.
  expect((await api(budi, "activity", { p_search: "%" })).items).toEqual([]);
});

test("updates arrive live on the customer's own channel, and on no other", async () => {
  const received: object[] = [];
  const overheard: object[] = [];
  const channelOf = async (client: Client) => {
    await client.realtime.setAuth();
    return (await client.rpc("my_channel")).data as string;
  };
  const listen = (client: Client, topic: string, isPrivate: boolean, into: object[], until: string) =>
    new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(`never became ${until}`)), 20_000);
      client
        .channel(topic, { config: { private: isPrivate } })
        .on("broadcast", { event: "transfer" }, ({ payload }) => into.push(payload))
        // The first device after a quiet time may be refused once; the client retries.
        .subscribe((status) => {
          if (status !== until) return;
          clearTimeout(timer);
          resolve();
        });
    });
  const [sariChannel] = await Promise.all([channelOf(sari), channelOf(budi), channelOf(stranger)]);
  await listen(sari, sariChannel, true, received, "SUBSCRIBED");
  // Budi is in the same bank, the stranger in none. Neither may listen to Sari,
  // and the project refuses public channels altogether.
  await Promise.all([
    listen(budi, sariChannel, true, overheard, "CHANNEL_ERROR"),
    listen(stranger, sariChannel, true, overheard, "CHANNEL_ERROR"),
  ]);
  const outsider = newVisitor();
  await listen(outsider, sariChannel, false, overheard, "CHANNEL_ERROR");

  const started = performance.now();
  const sent = await send(budi, newKey(), 2_000);
  while (received.length === 0 && performance.now() - started < 10_000) {
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  console.log(`live update after ${((performance.now() - started) / 1000).toFixed(1)}s`);
  expect(received[0]).toMatchObject({ transferId: sent.transferId, status: "completed" });
  // An ID and a status, nothing about the person or the amount.
  expect(Object.keys(received[0]).filter((key) => key !== "id").sort()).toEqual(["status", "transferId"]);
  await new Promise((resolve) => setTimeout(resolve, 1_000));
  expect(overheard).toEqual([]);
  await Promise.all([budi, sari, stranger, outsider].map((client) => client.removeAllChannels()));
});
