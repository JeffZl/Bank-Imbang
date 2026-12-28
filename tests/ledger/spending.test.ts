import { afterAll, beforeAll, expect, test } from "vitest";
import { brokenChecks, call, createBankOn, deleteBank, type Result, type TestBank } from "./bank";
import { sql } from "./project";

// What a customer spent in a month, with every amount worked out by hand.
let bank: TestBank;
beforeAll(async () => {
  bank = await createBankOn("2026-03-30", [100_000_000, 5_000_000]);
  await sql`insert into core.staff (bank_id, full_name, role) values (${bank.id}, 'Operasional', 'operations')`;
  await run("(select 1 from core.add_companies())");
  await run(`(select 1 from core.add_extras(${budi().customer}, ${budi().id}))`);
});
afterAll(async () => {
  await deleteBank(bank);
  await sql.end();
});

type Item = { id: string; slip: string; kind: string; amount: number; party: string | null };
type Spending = { total: number; groups: { kind: string; amount: number; count: number; percent: number; items: Item[] }[] };
const run = <T = Result & { goalId?: number; depositId?: number; accountId?: number }>(expression: string) => call<T>(sql, bank, expression);
const key = () => crypto.randomUUID();
const budi = () => bank.accounts[0];
const sari = () => bank.accounts[1];
const spent = (month: string, who = budi()) => run<Spending>(`core.spending(${who.customer}, '${month}')`);
const amounts = (s: Spending) => Object.fromEntries(s.groups.map((g) => [g.kind, g.amount]));
const send = (from: number, to: string, amount: number) =>
  run(`core.transfer_internal('${key()}', ${from}, '${to}', ${amount}, '', 'customer:${budi().customer}')`);
const outside = (amount: number) =>
  run(`core.send_transfer('${key()}', ${budi().id}, 'instant', 'sungai', '7100000012', ${amount}, '', 'customer:${budi().customer}')`);
const withdraw = (amount: number) =>
  run(`core.post_request('${key()}', 'cash_withdrawal', 'WDR', array[(null, ${budi().id}, 'debit', ${amount}),
    ('1010', null, 'credit', ${amount})]::core.entry[], 'staff:1')`);

test("a month without spending is empty", async () => {
  expect(await spent("2026-03-01")).toEqual({ total: 0, groups: [] });
});

test("every kind is counted once, and moves between own accounts are not", async () => {
  expect((await send(budi().id, sari().number, 2_000_000)).code).toBe("ok");
  expect((await outside(1_000_000)).code).toBe("ok");
  expect((await run(`core.card_purchase('${key()}', ${budi().customer}, 'kopi')`)).code).toBe("ok");
  expect((await run(`core.top_up('${key()}', ${budi().customer}, ${budi().id}, 25000)`)).code).toBe("ok");
  expect((await withdraw(300_000)).code).toBe("ok");

  // An own account, a goal, and a deposit: still the customer's money.
  const second = await run(`core.add_account(${budi().customer}, 'current', 'staff:1')`);
  const [{ number }] = await sql`select number from core.accounts where bank_id = ${bank.id} and id = ${second.accountId!}`;
  expect((await send(budi().id, number, 4_000_000)).code).toBe("ok");
  const { goalId } = await run(`core.create_goal('${key()}', ${budi().customer}, 'Liburan', 5000000)`);
  expect((await run(`core.move_goal('${key()}', ${budi().customer}, ${goalId}, ${budi().id}, 'in', 700000)`)).code).toBe("ok");
  const deposit = await run(`core.open_deposit('${key()}', ${budi().customer}, ${budi().id}, 10000000, 3, 'payout')`);
  expect(deposit.code).toBe("ok");

  const before = await spent("2026-03-01");
  // The fee of the transfer to the other bank is on its own.
  expect(amounts(before)).toEqual({ transfers: 3_000_000, cash: 300_000, card: 38_000, bills: 25_000, fees: 2_500 });
  expect(before.total).toBe(3_365_500);
  expect(before.groups.map((g) => [g.kind, g.count, g.percent])).toEqual(
    [["transfers", 2, 89], ["cash", 1, 9], ["card", 1, 1], ["bills", 1, 1], ["fees", 1, 0]]);
  // Each number leads to its slip, and shows only its own part.
  const [transfer] = before.groups[0].items;
  const [fee] = before.groups[4].items;
  expect([transfer.amount, fee.amount, fee.slip]).toEqual([1_000_000, 2_500, transfer.slip]);

  // Leaving the deposit early costs half a percent of it.
  expect((await run(`core.withdraw_deposit('${key()}', ${budi().customer}, ${deposit.depositId}, 9950000)`)).code).toBe("ok");
  const after = await spent("2026-03-01");
  expect(amounts(after)).toEqual({ ...amounts(before), fees: 52_500 });
  expect(after.total).toBe(3_415_500);

  // Whoever got the money did not spend any.
  expect(await spent("2026-03-01", sari())).toEqual({ total: 0, groups: [] });
  expect(await brokenChecks(bank)).toEqual([]);
});

test("money that came back does not count", async () => {
  const before = await spent("2026-03-01");
  const refused = await outside(5_000_000);
  expect((await spent("2026-03-01")).total).toBe(before.total + 5_002_500);
  expect(await run(`core.answer_transfer(${refused.transferId}, false)`)).toBe("ok");
  expect(await spent("2026-03-01")).toEqual(before);

  const taken = await withdraw(150_000);
  expect((await spent("2026-03-01")).total).toBe(before.total + 150_000);
  expect((await run(`core.reverse_journal('${key()}', ${taken.journalId}, 'uji', 'staff:1', 'staff:2')`)).code).toBe("ok");
  expect(await spent("2026-03-01")).toEqual(before);

  const wrong = await send(budi().id, sari().number, 10_000);
  expect((await run(`core.reverse_journal('${key()}', ${wrong.journalId}, 'uji', 'staff:1', 'staff:2')`)).code).toBe("ok");
  expect(await spent("2026-03-01")).toEqual(before);
});

test("a month follows the bank's own date, and only the newest entries are listed", async () => {
  const before = await spent("2026-03-01");
  await sql`update core.banks set business_date = '2026-04-01' where id = ${bank.id}`;
  await run(`(select count(core.transfer_internal('spending:many:' || i, ${budi().id}, '${sari().number}', 1000, '', 'system')) from generate_series(1, 55) as i)`);
  const april = await spent("2026-04-01");
  expect(amounts(april)).toEqual({ transfers: 55_000 });
  expect(april.groups[0]).toMatchObject({ count: 55, percent: 100 });
  expect(april.groups[0].items).toHaveLength(50);
  expect(await spent("2026-03-01")).toEqual(before);
  expect(await run(`core.spending_months(${budi().customer})`)).toEqual(["2026-04-01", "2026-03-01"]);
});
