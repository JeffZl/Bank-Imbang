import { afterAll, expect, test } from "vitest";
import { balances, brokenChecks, call, connections, createBankOn, deleteBank, type Result, type TestBank } from "./bank";
import { sql } from "./project";

// Time deposits: opened, matured, renewed, and broken early.
const banks: TestBank[] = [];
const db = connections(6);
afterAll(async () => {
  for (const bank of banks) await deleteBank(bank);
  await db.end();
});

type Withdraw = { early: boolean; amount: number; penalty: number; lost: number; interest: number; tax: number; total: number };
type Deposit = { id: number; accountId: number; number: string; amount: number; maturesOn: string; startsOn: string; renewals: number; rate: number; withdraw: Withdraw };
async function bankOn(date: string, amounts: number[]) {
  const bank = await createBankOn(date, amounts);
  banks.push(bank);
  return bank;
}
const open = (bank: TestBank, key: string, who: number, amount: number, months: number, end = "payout") => call<Result & { depositId?: number; minimum?: number }>(
  sql, bank, `core.open_deposit('deposit:${key}', ${bank.accounts[who].customer}, ${bank.accounts[who].id}, ${amount}, ${months}, '${end}')`);
const list = (bank: TestBank, who = 0) => call<Deposit[]>(sql, bank, `core.deposits_json(${bank.accounts[who].customer})`);
const withdraw = (bank: TestBank, key: string, who: number, id: number, total: number, on = sql) =>
  call(on, bank, `core.withdraw_deposit('deposit:${key}', ${bank.accounts[who].customer}, ${id}, ${total})`);
const day = async (bank: TestBank) => (await sql`select business_date::text as date from core.banks where id = ${bank.id}`)[0].date as string;
/** Closes every day up to and including this one, at most a month at a time. */
async function close(bank: TestBank, until: string) {
  while ((await day(bank)) <= until) {
    const next = new Date(Math.min(Date.parse(until), Date.parse(await day(bank)) + 20 * 86_400_000)).toISOString().slice(0, 10);
    expect(await call(sql, bank, `core.start_closing('staff:1', '${next}')`)).toEqual({ code: "ok" });
    for (let i = 0; i < 60 && (await sql`select 1 from core.banks where id = ${bank.id} and day_status = 'closing'`).length > 0; i++) {
      await call(sql, bank, "core.continue_closing(7)::text");
    }
  }
}
const savings = async (bank: TestBank, who = 0) => (await balances(bank))[who];
/** What the bank keeps from penalties. */
const penalties = async (bank: TestBank) => Number((await sql`select coalesce(sum(case side when 'credit' then amount else -amount end), 0) as total
  from core.journal_lines where bank_id = ${bank.id} and gl_code = '4050'`)[0].total);

test("a deposit pays its interest on the last day, as worked out by hand", async () => {
  const bank = await bankOn("2026-02-10", [40_050_000]);
  expect(await open(bank, "hand", 0, 36_500_000, 1)).toMatchObject({ code: "ok" });
  expect(await savings(bank)).toBe(3_550_000);
  expect((await list(bank))[0]).toMatchObject({ amount: 36_500_000, rate: 3, startsOn: "2026-02-10", maturesOn: "2026-03-10" });
  await close(bank, "2026-03-09");
  expect(await list(bank)).toHaveLength(1);
  const before = await savings(bank);
  await close(bank, "2026-03-10");
  // 36.500.000 x 3% / 365 = 3.000 a day, 28 days, less 20% tax.
  expect(await savings(bank) - before).toBe(36_500_000 + 84_000 - 16_800);
  expect(await list(bank)).toEqual([]);
  expect((await sql`select ended_as from core.deposits where bank_id = ${bank.id}`)[0].ended_as).toBe("matured");
  expect(await penalties(bank)).toBe(0);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("leaving early loses the interest and costs half a percent", async () => {
  const bank = await bankOn("2026-05-04", [50_000_000]);
  const { depositId } = await open(bank, "early", 0, 20_000_000, 12);
  await close(bank, "2026-05-09");
  const [d] = await list(bank);
  // 20.000.000 x 4% / 365 x 6 days = 13.150,7
  expect(d.withdraw).toEqual({ early: true, amount: 20_000_000, penalty: 100_000, lost: 13_150, interest: 0, tax: 0, total: 19_900_000 });
  expect((await withdraw(bank, "early:other", 0, depositId!, 20_000_000)).code).toBe("amount_changed");
  const before = await savings(bank);
  // Two taps with the same key, and a third with another one.
  const answers = await Promise.all([withdraw(bank, "early:out", 0, depositId!, 19_900_000, db), withdraw(bank, "early:out", 0, depositId!, 19_900_000, db),
    withdraw(bank, "early:again", 0, depositId!, 19_900_000, db)]);
  // Whichever key came first won, and both taps heard the same.
  expect(answers[1]).toEqual(answers[0]);
  expect([answers[0].code, answers[2].code].sort()).toEqual(["deposit_not_found", "ok"]);
  expect(await savings(bank)).toBe(before + 19_900_000);
  expect(await penalties(bank)).toBe(100_000);
  // Nothing is owed on it any more, also before the day closes.
  expect(await brokenChecks(bank)).toEqual([]);
});

test("customers who leave at the same moment do not disturb the books", async () => {
  const bank = await bankOn("2026-05-04", Array.from({ length: 6 }, (_, i) => 30_000_000 + i * 1_111_111));
  for (let i = 0; i < 6; i++) expect((await open(bank, `crowd:${i}`, i, 9_000_000 + i * 777_777, 6)).code).toBe("ok");
  await close(bank, "2026-05-06");
  const deposits = await Promise.all(bank.accounts.map(async (_, i) => (await list(bank, i))[0]));
  const answers = await Promise.all(deposits.map((d, i) => withdraw(bank, `crowd:out:${i}`, i, d.id, d.withdraw.total, db)));
  expect(answers.map((a) => a.code)).toEqual(Array(6).fill("ok"));
  expect(await brokenChecks(bank)).toEqual([]);
});

test("renewing keeps the day of the month, and pays interest to the account or adds it", async () => {
  const bank = await bankOn("2026-08-31", [60_000_000, 60_000_000]);
  await open(bank, "renew:a", 0, 10_000_000, 1, "renew_principal");
  await open(bank, "renew:b", 1, 10_000_000, 1, "renew_all");
  await close(bank, "2026-10-31");
  const [[a], [b]] = [await list(bank, 0), await list(bank, 1)];
  // 31 August, 30 September, 31 October, 30 November.
  expect(a).toMatchObject({ amount: 10_000_000, renewals: 2, startsOn: "2026-10-31", maturesOn: "2026-11-30" });
  // First 30 days: 24.657 less 4.931. Then 31 days on 10.019.726: 25.529 less 5.105.
  expect(b).toMatchObject({ amount: 10_000_000 + 19_726 + 20_424, renewals: 2, maturesOn: "2026-11-30" });
  const interest = await sql`select l.business_date::text as date, sum(case l.side when 'credit' then l.amount else -l.amount end)::int as net
    from core.journal_lines as l join core.journals as j on j.bank_id = l.bank_id and j.id = l.journal_id
    join core.interest_accruals as i on i.bank_id = j.bank_id and i.journal_id = j.id and i.account_id = ${a.accountId}
      and i.business_date = (select min(business_date) from core.interest_accruals where bank_id = j.bank_id and journal_id = j.id)
    where l.bank_id = ${bank.id} and l.account_id = ${bank.accounts[0].id} group by 1 order by 1`;
  expect([...interest]).toEqual([{ date: "2026-09-30", net: 19_726 }, { date: "2026-10-31", net: 25_479 - 5_095 }]);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("a frozen deposit waits without earning more, and is paid when it is released", async () => {
  const bank = await bankOn("2026-02-10", [40_000_000]);
  await open(bank, "frozen", 0, 36_500_000, 1);
  const [{ accountId, id }] = await list(bank);
  await sql`update core.accounts set status = 'frozen' where bank_id = ${bank.id} and id = ${accountId}`;
  await close(bank, "2026-03-13");
  expect((await list(bank))[0].withdraw).toMatchObject({ early: false, penalty: 0, interest: 84_000, total: 36_567_200 });
  expect((await withdraw(bank, "frozen:out", 0, id, 36_567_200)).code).toBe("account_not_active");
  await sql`update core.accounts set status = 'active' where bank_id = ${bank.id} and id = ${accountId}`;
  const before = await savings(bank);
  // After the last day the customer need not wait for the next closing.
  expect((await withdraw(bank, "frozen:out:2", 0, id, 36_567_200)).code).toBe("ok");
  expect(await savings(bank)).toBe(before + 36_567_200);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("what is refused: small, unknown, too many, and money from outside", async () => {
  const bank = await bankOn("2026-03-02", [100_000_000, 100_000_000]);
  const [a, b] = bank.accounts;
  expect(await open(bank, "no:small", 0, 7_999_999, 1)).toMatchObject({ code: "amount_too_small", minimum: 8_000_000 });
  expect((await open(bank, "no:term", 0, 10_000_000, 2)).code).toBe("invalid_term");
  expect((await open(bank, "no:end", 0, 10_000_000, 1, "keep")).code).toBe("not_allowed");
  expect((await open(bank, "no:money", 0, 99_950_001, 1)).code).toBe("insufficient_funds");
  expect((await call(sql, bank, `core.open_deposit('deposit:no:other', ${a.customer}, ${b.id}, 10000000, 1, 'payout')`)).code).toBe("account_not_found");
  const [, first] = [await open(bank, "no:1", 0, 8_000_000, 1), (await list(bank))[0]];
  expect((await call(sql, bank, `core.transfer_internal('deposit:in', ${b.id}, '${first.number}', 5000, '', 'customer:${b.customer}')`)).code).toBe("recipient_not_found");
  expect((await call(sql, bank, `core.transfer_internal('deposit:out', ${first.accountId}, '${b.number}', 5000, '', 'customer:${a.customer}')`)).code).toBe("account_not_found");
  expect((await call(sql, bank, `core.request_closing('deposit:close', ${first.accountId}, 'x', 'staff:1')`)).code).toBe("is_deposit");
  expect((await call(sql, bank, `core.add_account(${a.customer}, 'deposit', 'staff:1')`)).code).toBe("product_not_found");
  for (let i = 2; i <= 5; i++) expect((await open(bank, `no:${i}`, 0, 8_000_000, 1)).code).toBe("ok");
  expect((await open(bank, "no:6", 0, 8_000_000, 1)).code).toBe("too_many_deposits");
  // Someone else's deposit does not exist for you.
  expect((await withdraw(bank, "no:theirs", 1, first.id, first.withdraw.total)).code).toBe("deposit_not_found");
  expect((await call(sql, bank, `core.start_closing('staff:1', '2026-03-02')`)).code).toBe("ok");
  expect((await withdraw(bank, "no:closing", 0, first.id, first.withdraw.total)).code).toBe("day_closing");
  expect((await open(bank, "no:closing:2", 1, 8_000_000, 1)).code).toBe("day_closing");
});

test("a year with deposits of every kind ends with balanced books and the interest of a second calculation", async () => {
  const bank = await bankOn("2027-01-01", [200_000_000, 90_000_000, 60_000_000]);
  const made = [[0, 50_000_000, 1, "renew_all"], [0, 12_345_678, 3, "payout"], [1, 33_333_333, 6, "renew_principal"],
    [1, 8_000_000, 12, "payout"], [2, 9_999_999, 1, "renew_principal"]] as const;
  for (const [i, [who, amount, months, end]] of made.entries()) expect((await open(bank, `year:${i}`, who, amount, months, end)).code).toBe("ok");
  await close(bank, "2028-01-01");
  expect(await brokenChecks(bank)).toEqual([]);

  // Every term again, from the amount, the rate, and the calendar alone.
  const rate: Record<number, bigint> = { 1: 300n, 3: 325n, 6: 350n, 12: 400n };
  const month = (n: number) => new Date(Date.UTC(2027, n, 1));
  const expected: string[] = [];
  for (const [i, [, first, months, end]] of made.entries()) {
    let amount = BigInt(first);
    for (let from = 0; from + months <= 12; from += months) {
      const days = BigInt((month(from + months).getTime() - month(from).getTime()) / 86_400_000);
      const gross = (amount * rate[months] * days) / 3_650_000n;
      const net = gross - gross / 5n;
      expected.push(`${i} ${month(from + months).toISOString().slice(0, 10)} ${net}`);
      if (end === "payout") break;
      if (end === "renew_all") amount += net;
    }
  }
  const paid = await sql`
    select d.id, i.settled_on::text as date, (select sum(case side when 'credit' then amount else -amount end)
      from core.journal_lines where bank_id = d.bank_id and journal_id = i.journal_id and account_id is not null)::text as net
    from core.deposits as d join (select distinct bank_id, account_id, settled_on, journal_id from core.interest_accruals) as i
      on i.bank_id = d.bank_id and i.account_id = d.account_id and i.journal_id is not null
    where d.bank_id = ${bank.id} order by d.id, i.settled_on`;
  const ids = [...new Set(paid.map((row) => row.id as string))];
  expect(paid.map((row) => `${ids.indexOf(row.id)} ${row.date} ${row.net}`)).toEqual(expected);
  expect(expected).toHaveLength(12 + 1 + 2 + 1 + 12);
});
