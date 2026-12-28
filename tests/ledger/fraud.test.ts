import { afterAll, beforeAll, expect, test } from "vitest";
import { brokenChecks, call, connections, createBank, deleteBank, type Result, type TestBank } from "./bank";
import { sql } from "./project";

// The rules and the decisions, straight in the database, where a test can choose
// the time of a transfer. Every scenario uses customers of its own.
const db = connections(4);
let bank: TestBank;
let officer: number;
let next = 0;

beforeAll(async () => {
  bank = await createBank(60, 90_000_000);
  await sql`insert into core.staff (bank_id, full_name, role) values (${bank.id}, 'Petugas', 'fraud_officer'), (${bank.id}, 'Penyelia', 'supervisor')`;
  [{ id: officer }] = await sql`select id::int as id from core.staff where bank_id = ${bank.id} and role = 'fraud_officer'`;
});
afterAll(async () => {
  await deleteBank(bank);
  await Promise.all([db.end(), sql.end()]);
});

type Account = TestBank["accounts"][number];
const people = (count: number) => bank.accounts.slice(next, (next += count));
const run = <T = Result>(expression: string) => call<T>(db, bank, expression);
/** A time yesterday in Jakarta, so the bank's own opening deposits come later. */
const at = (time: string) =>
  `(((now() at time zone 'Asia/Jakarta')::date - 1) + time '${time}') at time zone 'Asia/Jakarta'`;
const send = (from: Account, to: Account, amount: number, time = "12:00") =>
  run(`core.transfer_internal('${crypto.randomUUID()}', ${from.id}, '${to.number}', ${amount}, '', 'customer:${from.customer}', ${at(time)})`);
const deposit = (to: Account, amount: number, time: string) =>
  run(`core.post_request('${crypto.randomUUID()}', 'cash_deposit', 'DEP', array[('1010', null, 'debit', ${amount}), (null, ${to.id}, 'credit', ${amount})]::core.entry[], 'staff:1', ${at(time)})`);
const rulesOf = async (who: Account) =>
  (await sql`select l.rule from core.fraud_alerts as l join core.fraud_cases as c on c.bank_id = l.bank_id and c.id = l.case_id
    where c.bank_id = ${bank.id} and c.customer_id = ${who.customer} order by l.rule`).map((row) => row.rule);
const caseOf = async (who: Account) =>
  (await sql`select max(id)::int as id from core.fraud_cases where bank_id = ${bank.id} and customer_id = ${who.customer}`)[0].id as number;
const decide = (id: number, action: string, note = "Sudah ditelepon") =>
  run<Result & { status?: string }>(`core.decide_case(${id}, '${action}', '${note}', ${officer})`);
const money = async (who: Account) =>
  (await sql`select ledger::float8 as ledger, held::float8 as held from core.account_balances where bank_id = ${bank.id} and account_id = ${who.id}`)[0];
const statusOf = async (id?: number) =>
  (await sql`select status from core.transfers where bank_id = ${bank.id} and id = ${id!}`)[0].status;

test("5 transfers in 10 minutes, but not 4, and not 5 in a little longer", async () => {
  const [a, b, c] = people(3);
  for (const time of ["10:00", "10:01", "10:02", "10:03"]) await send(a, c, 10_000, time);
  expect(await rulesOf(a)).toEqual([]);
  await send(a, c, 10_000, "10:09:59");
  expect(await rulesOf(a)).toEqual(["many"]);
  // The first one is exactly ten minutes old by now.
  for (const time of ["10:00", "10:01", "10:02", "10:03", "10:10"]) await send(b, c, 10_000, time);
  expect(await rulesOf(b)).toEqual([]);
});

test("a large transfer to someone new at night is held first", async () => {
  const cases: [string, number, boolean][] = [
    ["22:59:59", 10_000_000, false], ["23:00", 10_000_000, true], ["23:00", 9_999_999, false],
    ["04:59:59", 10_000_000, true], ["05:00", 10_000_000, false],
  ];
  for (const [time, amount, held] of cases) {
    const [a, b] = people(2);
    expect((await send(a, b, amount, time)).code, `${time} ${amount}`).toBe(held ? "held" : "ok");
    expect(await rulesOf(a), `${time} ${amount}`).toEqual(held ? ["night"] : []);
  }
  const [a, b] = people(2);
  await send(a, b, 1_000, "12:00");
  expect((await send(a, b, 10_000_000, "23:30")).code).toBe("ok");
});

test("3 transfers just below the approval limit in one day", async () => {
  const cases: [number, string[]][] = [
    [20_000_000, ["near_limit"]], [24_999_999, ["near_limit"]], [19_999_999, []],
  ];
  for (const [amount, rules] of cases) {
    const [a, b] = people(2);
    await send(a, b, amount, "09:00");
    await send(a, b, amount, "11:00");
    expect(await rulesOf(a)).toEqual([]);
    await send(a, b, amount, "13:00");
    expect(await rulesOf(a), String(amount)).toEqual(rules);
  }
});

test("a large transfer within an hour of a new PIN is held first", async () => {
  const cases: [string, number, boolean][] = [
    ["12:59:59", 10_000_000, true], ["13:00", 10_000_000, false], ["12:30", 9_999_999, false],
  ];
  for (const [time, amount, held] of cases) {
    const [a, b] = people(2);
    await run(`(select core.set_pin(${a.customer}, '654321') is not null)`);
    await sql.unsafe(`update core.pins set changed_at = ${at("12:00")} where bank_id = '${bank.id}' and customer_id = ${a.customer}`);
    expect((await send(a, b, amount, time)).code, `${time} ${amount}`).toBe(held ? "held" : "ok");
    expect(await rulesOf(a)).toEqual(held ? ["new_pin"] : []);
  }
});

test("money that comes in and almost all goes out within 30 minutes", async () => {
  const cases: [number, number, string, string[]][] = [
    [5_000_000, 4_500_000, "10:29:59", ["pass_through"]], [5_000_000, 4_499_999, "10:20", []],
    [4_999_999, 4_999_999, "10:20", []], [5_000_000, 5_000_000, "10:30", []],
  ];
  for (const [amount, out, time, rules] of cases) {
    const [a, b] = people(2);
    await deposit(a, amount, "10:00");
    await send(a, b, out, time);
    expect(await rulesOf(a), `${amount} ${out} ${time}`).toEqual(rules);
  }
  // In several parts, it is still the same money.
  const [a, b, c] = people(3);
  await deposit(a, 6_000_000, "10:00");
  await send(a, b, 3_000_000, "10:05");
  expect(await rulesOf(a)).toEqual([]);
  await send(a, c, 2_400_000, "10:06");
  expect(await rulesOf(a)).toEqual(["pass_through"]);
});

test("only what customers send is watched, and never between their own accounts", async () => {
  const [a, b] = people(2);
  const own = await run<number>(`core.open_account(${a.customer}, 'savings')`);
  const [{ number }] = await sql`select number from core.accounts where bank_id = ${bank.id} and id = ${own}`;
  for (let i = 0; i < 6; i++) await send(a, { id: own, number, customer: a.customer }, 12_000_000, "23:30");
  for (let i = 0; i < 6; i++) {
    const key = crypto.randomUUID();
    await run(`core.transfer_internal('${key}', ${b.id}, '${a.number}', 10000000, '', 'system', ${at("23:30")})`);
  }
  expect([await rulesOf(a), await rulesOf(b)]).toEqual([[], []]);
});

test("clearing a case sends the transfer once, or passes it to a supervisor", async () => {
  const [a, b] = people(2);
  const small = await send(a, b, 10_000_000, "23:10");
  const large = await send(a, b, 25_000_000, "23:11");
  expect([small.code, large.code]).toEqual(["held", "held"]);
  expect(await money(a)).toEqual({ ledger: 90_000_000, held: 35_000_000 });
  const id = await caseOf(a);
  expect((await decide(id, "clear", " ")).code).toBe("reason_required");
  // Two clicks at the same moment, and once more later.
  const answers = await Promise.all([decide(id, "clear"), decide(id, "clear")]);
  expect([...answers, await decide(id, "clear")]).toEqual(Array(3).fill({ code: "ok", status: "cleared" }));
  expect(await decide(id, "freeze")).toEqual({ code: "already_decided", status: "cleared" });
  expect(await money(a)).toEqual({ ledger: 80_000_000, held: 25_000_000 });
  expect([await statusOf(small.transferId), await statusOf(large.transferId)]).toEqual(["completed", "held"]);
  const requests = await sql`select amount::int from core.approval_requests where bank_id = ${bank.id} and transfer_id = ${large.transferId!} and status = 'pending'`;
  expect([...requests]).toEqual([{ amount: 25_000_000 }]);
});

test("clearing checks every rule again", async () => {
  const [a, b] = people(2);
  const held = await send(a, b, 10_000_000, "23:10");
  await sql`update core.accounts set status = 'closed' where bank_id = ${bank.id} and id = ${b.id}`;
  expect((await decide(await caseOf(a), "clear")).code).toBe("ok");
  expect(await statusOf(held.transferId)).toBe("rejected");
  expect(await money(a)).toEqual({ ledger: 90_000_000, held: 0 });
  await sql`update core.accounts set status = 'active' where bank_id = ${bank.id} and id = ${b.id}`;
});

test("freezing returns all waiting money, and opening again needs a supervisor", async () => {
  const [a, b] = people(2);
  const review = await send(a, b, 10_000_000, "12:00");
  const forFraud = await send(a, people(1)[0], 10_000_000, "23:10");
  const forSupervisor = await send(a, b, 30_000_000, "23:12");
  expect([review.code, forFraud.code, forSupervisor.code]).toEqual(["ok", "held", "held"]);
  const id = await caseOf(a);
  // Clearing and freezing at the same moment: exactly one of them happens.
  const answers = await Promise.all([decide(id, "freeze"), decide(id, "freeze")]);
  expect(answers).toEqual(Array(2).fill({ code: "ok", status: "frozen" }));
  expect(await money(a)).toEqual({ ledger: 80_000_000, held: 0 });
  expect([await statusOf(forFraud.transferId), await statusOf(forSupervisor.transferId)]).toEqual(["rejected", "rejected"]);
  expect((await send(a, b, 1_000)).code).toBe("account_not_active");
  expect((await send(b, a, 1_000)).code).toBe("ok");

  const key = crypto.randomUUID();
  const ask = (k: string) => run<Result & { requestId: number }>(`core.request_unfreeze('${k}', ${a.id}, 'Sudah jelas', 'staff:${officer}')`);
  const asked = await ask(key);
  expect(asked.code).toBe("held");
  expect(await ask(key)).toEqual(asked);
  expect((await ask(crypto.randomUUID())).code).toBe("already_requested");
  const approve = (staff: number) => run<Result & { status: string }>(`core.decide_request(${asked.requestId}, true, null, ${staff})`);
  expect((await approve(officer)).code).toBe("own_request");
  expect((await approve(officer + 1)).status).toBe("approved");
  expect((await send(a, b, 1_000)).code).toBe("ok");
});

test("a freeze and a clear at the same moment: only one counts", async () => {
  const [a, b] = people(2);
  const held = await send(a, b, 10_000_000, "23:10");
  const id = await caseOf(a);
  const answers = await Promise.all([decide(id, "clear"), decide(id, "freeze")]);
  expect(answers.map((r) => r.code).sort()).toEqual(["already_decided", "ok"]);
  const { ledger, held: onHold } = await money(a);
  expect(onHold).toBe(0);
  expect([ledger, await statusOf(held.transferId)]).toEqual(
    answers[0].code === "ok" ? [80_000_000, "completed"] : [90_000_000, "rejected"]);
});

test("a transfer nobody looked at expires, and its case stays open", async () => {
  const [a, b] = people(2);
  const held = await send(a, b, 10_000_000, "23:10");
  await sql`update core.transfers set review_until = now() - interval '1 second' where bank_id = ${bank.id} and id = ${held.transferId!}`;
  await sql`select core.expire_approvals()`;
  expect(await statusOf(held.transferId)).toBe("expired");
  expect(await money(a)).toEqual({ ledger: 90_000_000, held: 0 });
  const [{ status }] = await sql`select status from core.fraud_cases where bank_id = ${bank.id} and id = ${await caseOf(a)}`;
  expect(status).toBe("open");
});

test("the books are right after all of it", async () => {
  expect(await brokenChecks(bank)).toEqual([]);
});
