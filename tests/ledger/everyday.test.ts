import { afterAll, beforeAll, expect, test } from "vitest";
import { brokenChecks, call, connections, createBank, deleteBank, type Result, type TestBank } from "./bank";
import { sql } from "./project";

// Bills, the card, savings goals, scheduled transfers, and the customer's own
// daily limit, straight in the database.
const PARALLEL = 6;
const db = connections(PARALLEL);
const START = 20_000_000;
let bank: TestBank;
let next = 0;

type Account = TestBank["accounts"][number];
type Reply = Result & { goalId?: number; scheduleId?: number; remaining?: number; done?: number; failed?: number; left?: number };
const run = <T = Reply>(expression: string) => call<T>(db, bank, expression);
const key = () => crypto.randomUUID();
/** Someone new, with a card and two unpaid bills. */
async function person(): Promise<Account> {
  const who = bank.accounts[next++];
  await run(`(select 1 from core.add_extras(${who.customer}, ${who.id}))`);
  return who;
}
const ledger = async (id: number) =>
  (await sql`select ledger::float8 as n from core.account_balances where bank_id = ${bank.id} and account_id = ${id}`)[0].n as number;
const bills = (who: Account) => sql<{ id: number; amount: number; total: number; paid: boolean }[]>`
  select b.id::int, b.amount::float8 as amount, (b.amount + c.fee)::float8 as total, b.transfer_id is not null as paid from core.bills as b
  join core.companies as c on c.bank_id = b.bank_id and c.code = b.company_code
  where b.bank_id = ${bank.id} and b.customer_id = ${who.customer} order by b.id`;
const buy = (who: Account, shop: string) => run(`core.card_purchase('${key()}', ${who.customer}, '${shop}')`);
const goal = async (who: Account, name = "Liburan") => {
  const { goalId } = await run(`core.create_goal('${key()}', ${who.customer}, '${name}', 5000000)`);
  const [g] = await sql`select account_id::int as account from core.goals where bank_id = ${bank.id} and id = ${goalId!}`;
  return { id: goalId!, account: g.account as number };
};
const move = (who: Account, id: number, action: string, amount: number | null, to = who.id) =>
  run(`core.move_goal('${key()}', ${who.customer}, ${id}, ${to}, '${action}', ${amount})`);
const send = (from: Account, to: Account, amount: number, actor = `customer:${from.customer}`) =>
  run(`core.transfer_internal('${key()}', ${from.id}, '${to.number}', ${amount}, '', '${actor}')`);
const today = async () => (await sql`select business_date::text as d from core.banks where id = ${bank.id}`)[0].d as string;
const later = (date: string, days: number) => new Date(Date.parse(date) + days * 86_400_000).toISOString().slice(0, 10);
const schedule = async (from: Account, to: Account, amount: number, repeat = "once", date?: string) =>
  run(`core.create_schedule('${key()}', ${from.customer}, ${from.id}, 'internal', null, '${to.number}', ${amount}, '', '${repeat}', '${date ?? (await today())}')`);
const planned = async (id: number) =>
  (await sql`select status, next_date::text as next, last_code as last from core.scheduled_transfers where bank_id = ${bank.id} and id = ${id}`)[0];
const limit = (who: Account, amount: number | null) =>
  sql`update core.customers set daily_limit = ${amount} where bank_id = ${bank.id} and id = ${who.customer}`;

beforeAll(async () => {
  bank = await createBank(40, START);
  await sql`insert into core.staff (bank_id, full_name, role) values (${bank.id}, 'Operasional', 'operations')`;
  await run("(select 1 from core.add_companies())");
  await Promise.all(Array.from({ length: PARALLEL }, () => db`select pg_sleep(0.3)`));
});
afterAll(async () => {
  await deleteBank(bank);
  await Promise.all([db.end(), sql.end()]);
});

test("a bill is paid once: with one key, and with two at the same moment", async () => {
  const a = await person();
  const [first, second] = await bills(a);
  const k = key();
  const same = await Promise.all([1, 2, 3].map(() => run(`core.pay_bill('${k}', ${a.customer}, ${first.id}, ${a.id})`)));
  expect(new Set(same.map((r) => r.transferId)).size).toBe(1);
  expect(await ledger(a.id)).toBe(START - first.total);

  const two = await Promise.all([1, 2].map(() => run(`core.pay_bill('${key()}', ${a.customer}, ${second.id}, ${a.id})`)));
  expect(two.map((r) => r.code).sort()).toEqual(["bill_paid", "ok"]);
  expect(await ledger(a.id)).toBe(START - first.total - second.total);
  // Someone else's bill does not exist for them.
  const b = await person();
  expect((await run(`core.pay_bill('${key()}', ${a.customer}, ${(await bills(b))[0].id}, ${a.id})`)).code).toBe("bill_not_found");
  expect((await run(`core.pay_bill('${key()}', ${b.customer}, ${(await bills(b))[0].id}, ${a.id})`)).code).toBe("account_not_found");
  expect(await brokenChecks(bank)).toEqual([]);
});

test("phone credit is sold in the offered amounts only", async () => {
  const a = await person();
  const top = (amount: number) => run(`core.top_up('${key()}', ${a.customer}, ${a.id}, ${amount})`);
  expect(await Promise.all([24_999, 25_000, 0, -25_000].map((n) => top(n).then((r) => r.code)))).toEqual(
    ["invalid_amount", "ok", "invalid_amount", "invalid_amount"]);
  expect(await ledger(a.id)).toBe(START - 25_000);
});

test("no number the bank makes up could be a real one", async () => {
  await person();
  const cards = await sql`select number from core.cards where bank_id = ${bank.id}`;
  const luhn = (n: string) => [...n].reverse().reduce((sum, d, i) => sum + (i % 2 ? (Number(d) * 2 > 9 ? Number(d) * 2 - 9 : Number(d) * 2) : Number(d)), 0) % 10 === 0;
  expect(cards.length).toBeGreaterThan(0);
  for (const { number } of cards) {
    expect(number).toMatch(/^00\d{14}$/);
    expect(luhn(number), number).toBe(false);
  }
  await expect(sql`update core.cards set number = '4111111111111111' where bank_id = ${bank.id}`).rejects.toThrow(/check constraint/);
  for (const { number } of await sql`select number from core.bills where bank_id = ${bank.id}`) expect(number).toMatch(/^[A-Z]{2}-\d{6}$/);
});

test("the card stops at its limits, also when several shops ask at once", async () => {
  const a = await person();
  expect((await buy(a, "elektronik")).code).toBe("card_limit_each");
  const set = (each: number, daily: number) => sql`update core.cards set limit_each = ${each}, limit_daily = ${daily} where bank_id = ${bank.id} and customer_id = ${a.customer}`;
  // Exactly the price is allowed, one rupiah less is not.
  await set(474_999, 1_425_000);
  expect((await buy(a, "toko")).code).toBe("card_limit_each");
  await set(475_000, 1_425_000);
  const answers = await Promise.all(Array.from({ length: 6 }, () => buy(a, "toko")));
  expect(answers.map((r) => r.code).sort()).toEqual([...Array(3).fill("card_limit_daily"), ...Array(3).fill("ok")]);
  expect(await ledger(a.id)).toBe(START - 1_425_000);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("only the side that blocked a card opens it again", async () => {
  const a = await person();
  const block = (blocked: boolean, actor: string) => run(`core.set_card_block(${a.customer}, ${blocked}, '${actor}', 'uji')`).then((r) => r.code);
  const me = `customer:${a.customer}`;
  expect(await block(true, me)).toBe("ok");
  expect((await buy(a, "kopi")).code).toBe("card_blocked");
  expect(await block(false, "staff:1")).toBe("blocked_by_customer");
  expect(await block(false, me)).toBe("ok");
  // The bank's block replaces the customer's, not the other way round.
  await block(true, me);
  expect(await block(true, "staff:1")).toBe("ok");
  expect(await block(true, me)).toBe("ok");
  expect(await block(false, me)).toBe("blocked_by_bank");
  expect(await block(false, "staff:1")).toBe("ok");
  expect((await buy(a, "kopi")).code).toBe("ok");
});

test("a goal takes, gives back, and closes to the rupiah", async () => {
  const [a, b] = [await person(), await person()];
  const g = await goal(a);
  expect((await move(a, g.id, "in", 3_000_001)).code).toBe("ok");
  // Two at once that together exceed it.
  const out = await Promise.all([1, 2].map(() => move(a, g.id, "out", 2_000_000)));
  expect(out.map((r) => r.code).sort()).toEqual(["insufficient_funds", "ok"]);
  expect([await ledger(a.id), await ledger(g.account)]).toEqual([START - 1_000_001, 1_000_001]);

  // Only its owner, only their own accounts, and never through a transfer.
  expect((await move(b, g.id, "out", 1)).code).toBe("goal_not_found");
  expect((await move(a, g.id, "out", 1, b.id)).code).toBe("account_not_found");
  const [{ number }] = await sql`select number from core.accounts where bank_id = ${bank.id} and id = ${g.account}`;
  expect((await run(`core.transfer_internal('${key()}', ${b.id}, '${number}', 1000, '', 'system')`)).code).toBe("recipient_not_found");
  expect((await run(`core.transfer_internal('${key()}', ${g.account}, '${b.number}', 1000, '', 'system')`)).code).toBe("account_not_found");
  expect((await run(`core.receive_transfer('${key()}', '${number}', 1000, 'sungai', '7100000012', '', 'system')`)).code).toBe("recipient_not_found");

  const closed = await Promise.all([1, 2].map(() => move(a, g.id, "close", null)));
  expect(closed.map((r) => r.code).sort()).toEqual(["goal_not_found", "ok"]);
  expect([await ledger(a.id), await ledger(g.account)]).toEqual([START, 0]);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("a customer has five goals at most, which leave room for five accounts", async () => {
  const a = await person();
  const made = [];
  for (let i = 0; i < 6; i++) made.push((await run(`core.create_goal('${key()}', ${a.customer}, 'Tujuan ${i}', 1000)`)).code);
  expect(made).toEqual([...Array(5).fill("ok"), "too_many_goals"]);
  expect((await run(`core.add_account(${a.customer}, 'goal', 'staff:1')`)).code).toBe("product_not_found");
  // The rest of a closed account never goes into a goal.
  expect((await run(`core.request_closing('${key()}', ${a.id}, 'pindah', 'staff:1')`)).code).toBe("last_account");
  expect((await run(`core.add_account(${a.customer}, 'current', 'staff:1')`)).code).toBe("ok");
});

test("the own limit covers transfers and bills, not the card or goals", async () => {
  const [a, b] = [await person(), await person()];
  const [first, second] = await bills(a);
  await limit(a, 1_000_000 + first.amount);
  expect((await send(a, b, 1_000_000)).code).toBe("ok");
  expect(await send(a, b, first.amount + 1)).toMatchObject({ code: "own_limit", remaining: first.amount });
  expect((await run(`core.pay_bill('${key()}', ${a.customer}, ${first.id}, ${a.id})`)).code).toBe("ok");
  expect((await run(`core.pay_bill('${key()}', ${a.customer}, ${second.id}, ${a.id})`)).code).toBe("own_limit");
  expect((await run(`core.top_up('${key()}', ${a.customer}, ${a.id}, 25000)`)).code).toBe("own_limit");
  expect((await run(`core.send_transfer('${key()}', ${a.id}, 'instant', 'sungai', '7100000012', 1, '', 'system')`)).code).toBe("own_limit");
  expect((await buy(a, "kopi")).code).toBe("ok");
  expect((await move(a, (await goal(a)).id, "in", 500_000)).code).toBe("ok");
  // Money that comes in does not count, and turning it off opens everything.
  expect((await send(b, a, 10_000)).code).toBe("ok");
  await limit(a, null);
  expect((await send(a, b, 2_000_000)).code).toBe("ok");
});

test("two transfers at once cannot pass the own limit together", async () => {
  const [a, b] = [await person(), await person()];
  await limit(a, 1_000_000);
  const answers = await Promise.all(Array.from({ length: 5 }, () => send(a, b, 400_000)));
  expect(answers.map((r) => r.code).sort()).toEqual(["ok", "ok", "own_limit", "own_limit", "own_limit"]);
});

test("nothing leaves a frozen account", async () => {
  const [a, b] = [await person(), await person()];
  const g = await goal(a);
  await move(a, g.id, "in", 100_000);
  const { scheduleId } = await schedule(a, b, 5_000);
  await run(`core.set_account_status(${a.id}, 'frozen', 'uji', 'staff:1')`);
  const [bill] = await bills(a);
  const before = await ledger(a.id);
  expect((await run(`core.pay_bill('${key()}', ${a.customer}, ${bill.id}, ${a.id})`)).code).toBe("account_not_active");
  expect((await buy(a, "kopi")).code).toBe("account_not_active");
  expect((await move(a, g.id, "in", 1_000)).code).toBe("account_not_active");
  await run("core.run_schedules('staff:1')");
  expect(await planned(scheduleId!)).toMatchObject({ status: "finished", last: "account_not_active" });
  expect(await ledger(a.id)).toBe(before);
  expect((await bills(a))[0].paid).toBe(false);
});

test("bills and purchases are not transfers for the fraud rules", async () => {
  const a = await person();
  for (let i = 0; i < 6; i++) expect((await buy(a, "kopi")).code).toBe("ok");
  for (let i = 0; i < 4; i++) await send(a, bank.accounts[39], 10_000);
  const alerts = () => sql`select l.rule from core.fraud_alerts as l join core.fraud_cases as c on c.bank_id = l.bank_id and c.id = l.case_id
    where l.bank_id = ${bank.id} and c.customer_id = ${a.customer}`;
  expect(await alerts()).toHaveLength(0);
  await send(a, bank.accounts[39], 10_000);
  expect((await alerts()).map((x) => x.rule)).toEqual(["many"]);
});

test("a scheduled transfer needs an amount, a date, and a recipient that can work", async () => {
  const [a, b] = [await person(), await person()];
  const day = await today();
  expect((await schedule(a, b, 24_999_999)).code).toBe("ok");
  expect((await schedule(a, b, 25_000_000)).code).toBe("too_large_to_schedule");
  expect((await schedule(a, b, 0)).code).toBe("invalid_amount");
  expect((await schedule(a, b, 1_000, "once", later(day, -1))).code).toBe("invalid_date");
  expect((await schedule(a, b, 1_000, "daily")).code).toBe("invalid_date");
  expect((await schedule(a, a, 1_000)).code).toBe("same_account");
  await sql`update core.scheduled_transfers set status = 'cancelled', next_date = null where bank_id = ${bank.id} and customer_id = ${a.customer}`;
});

test("a day that runs twice, or twice at once, pays once", async () => {
  const [a, b, c] = [await person(), await person(), await person()];
  const day = await today();
  const weekly = (await schedule(a, b, 100_000, "weekly")).scheduleId!;
  const once = (await schedule(a, c, 50_000)).scheduleId!;
  const poor = (await schedule(b, c, 24_000_000)).scheduleId!;
  const tomorrow = (await schedule(a, b, 7, "once", later(day, 1))).scheduleId!;
  const runs = await Promise.all([1, 2, 3].map(() => run("core.run_schedules('staff:1')")));
  expect(runs.reduce((n, r) => n + r.done!, 0)).toBe(2);
  expect(runs.reduce((n, r) => n + r.failed!, 0)).toBe(1);
  expect([await ledger(a.id), await ledger(b.id), await ledger(c.id)]).toEqual([START - 150_000, START + 100_000, START + 50_000]);
  expect(await planned(weekly)).toMatchObject({ status: "active", last: "ok", next: later(day, 7) });
  expect(await planned(once)).toMatchObject({ status: "finished", last: "ok", next: null });
  // Refused once, and not tried again by itself.
  expect(await planned(poor)).toMatchObject({ status: "finished", last: "insufficient_funds" });
  expect(await planned(tomorrow)).toMatchObject({ status: "active", next: later(day, 1) });

  // Two weeks nobody ran it: every missed date is paid, each one once.
  await sql`update core.banks set business_date = business_date + 15 where id = ${bank.id}`;
  expect(await run("core.run_schedules('staff:1')")).toMatchObject({ done: 3, failed: 0, left: 0 });
  expect(await run("core.run_schedules('staff:1')")).toMatchObject({ done: 0, failed: 0, left: 0 });
  expect(await planned(weekly)).toMatchObject({ next: later(day, 21) });
  expect(await ledger(a.id)).toBe(START - 350_007);
  await sql`update core.banks set business_date = business_date - 15 where id = ${bank.id}`;
  expect(await brokenChecks(bank)).toEqual([]);
});

test("the 31st becomes the last day of a shorter month, and the 31st again", async () => {
  const dates = await run<string[]>(`(select jsonb_agg(core.next_run('2027-10-31', 'monthly', d)) from unnest(array['2027-10-30',
    '2027-10-31', '2027-11-30', '2027-12-31', '2028-01-31', '2028-02-29', '2028-03-31']::date[]) as d)`);
  expect(dates).toEqual(["2027-10-31", "2027-11-30", "2027-12-31", "2028-01-31", "2028-02-29", "2028-03-31", "2028-04-30"]);
});

test("scheduled transfers run beside other payments without a deadlock", async () => {
  const people = await Promise.all(Array.from({ length: 6 }, person));
  for (const [i, who] of people.entries()) await schedule(who, people[(i + 1) % 6], 1_000 + i, "weekly");
  const others = Array.from({ length: 60 }, (_, i) => i % 12 === 0
    ? run("core.run_schedules('staff:1')")
    : send(people[i % 6], people[(i * 5 + 1) % 6 === i % 6 ? (i + 1) % 6 : (i * 5 + 1) % 6], 10_000 + i, "system"));
  const answers = await Promise.all(others);
  expect(new Set(answers.map((r) => r.code))).toEqual(new Set(["ok"]));
  await run("core.run_schedules('staff:1')");
  const [due] = await sql`select count(*)::int as n from core.scheduled_transfers where bank_id = ${bank.id} and status = 'active'
    and next_date <= (select business_date from core.banks where id = ${bank.id})`;
  expect(due.n).toBe(0);
  const [sent] = await sql`select count(*)::int as n from core.transfers where bank_id = ${bank.id} and request_key like 'schedule:%'
    and from_account_id in ${sql(people.map((p) => p.id))}`;
  expect(sent.n).toBe(6);
  expect(await brokenChecks(bank)).toEqual([]);
});
