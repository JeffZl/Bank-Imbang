import { afterAll, beforeAll, expect, test } from "vitest";
import { balances, call, createBankOn, deleteBank, transfer, type TestBank } from "./bank";
import { sql } from "./project";

// Financial reports and statements, over the end of a year. Every number is
// worked out a second time here, straight from the journal lines.
let bank: TestBank;
const start = "2026-11-28";
beforeAll(async () => {
  bank = await createBankOn(start, [90_000_000, 12_000_000]);
  const [budi, sari] = bank.accounts;
  const close = async (until: string) => {
    expect(await call(sql, bank, `core.start_closing('staff:1', '${until}')`)).toEqual({ code: "ok" });
    for (let i = 0; i < 60 && (await sql`select 1 from core.banks where id = ${bank.id} and day_status = 'closing'`).length > 0; i++) {
      await call(sql, bank, "core.continue_closing(7)::text");
    }
  };
  expect((await call(sql, bank, transfer("reports:r1", budi.id, sari.number, 1_250_000))).code).toBe("ok");
  expect((await call<{ code: string }>(sql, bank,
    `core.open_deposit('deposit:reports-2', ${budi.customer}, ${budi.id}, 20000000, 12, 'payout')`)).code).toBe("ok");
  await close("2026-12-20");
  const [deposit] = await call<{ id: number; withdraw: { total: number } }[]>(sql, bank, `core.deposits_json(${budi.customer})`);
  expect((await call(sql, bank, `core.withdraw_deposit('deposit:reports-3', ${budi.customer}, ${deposit.id}, ${deposit.withdraw.total})`)).code).toBe("ok");
  expect((await call(sql, bank, transfer("reports:r4", sari.id, budi.number, 777_777))).code).toBe("ok");
  await close("2027-01-15");
  await close("2027-02-03");
}, 120_000);
afterAll(() => deleteBank(bank));

type Amounts = { day: number; month: number; year: number };
type Reports = {
  date: string; firstDate: string; lastDate: string;
  balance: { accounts: { code: string; amount: number }[] } & Record<"assets" | "liabilities" | "equity" | "liabilitiesAndEquity" | "profitBefore" | "profitYear", number>;
  result: { accounts: ({ code: string } & Amounts)[]; income: Amounts; expense: Amounts; profit: Amounts };
};
const report = (date: string | null) => call<Reports>(sql, bank, `core.financial_reports(${date ? `'${date}'` : "null"})`);
/** Debits less credits of each kind of account between two days. */
async function moved(from: string, to: string) {
  const [row] = await sql`select
      coalesce(sum(x.net) filter (where gl_code like '1%'), 0) as assets, coalesce(-sum(x.net) filter (where gl_code like '2%'), 0) as liabilities,
      coalesce(-sum(x.net) filter (where gl_code like '3%'), 0) as capital, coalesce(-sum(x.net) filter (where gl_code like '4%'), 0) as income,
      coalesce(sum(x.net) filter (where gl_code like '5%'), 0) as expense
    from core.journal_lines, lateral (select case side when 'debit' then amount else -amount end as net) as x
    where bank_id = ${bank.id} and business_date between ${from} and ${to}`;
  return Object.fromEntries(Object.entries(row).map(([name, value]) => [name, Number(value)])) as Record<string, number>;
}

test("both reports agree with the journal lines on any closed day", async () => {
  for (const date of [start, "2026-12-20", "2026-12-21", "2026-12-31", "2027-01-01", "2027-01-31", "2027-02-03"]) {
    const { balance, result, ...r } = await report(date);
    expect(r).toMatchObject({ date, firstDate: start, lastDate: "2027-02-03" });
    const all = await moved("2000-01-01", date);
    expect(balance, date).toMatchObject({ assets: all.assets, liabilities: all.liabilities, equity: all.capital + all.income - all.expense });
    expect(balance.assets).toBe(balance.liabilitiesAndEquity);
    expect(balance.profitBefore + balance.profitYear).toBe(all.income - all.expense);
    for (const [period, from] of [["day", date], ["month", `${date.slice(0, 7)}-01`], ["year", `${date.slice(0, 4)}-01-01`]] as const) {
      const part = await moved(from, date);
      expect(result.income[period], `${date} ${period}`).toBe(part.income);
      expect(result.expense[period], `${date} ${period}`).toBe(part.expense);
      expect(result.profit[period]).toBe(part.income - part.expense);
      expect(result.accounts.filter((a) => a.code.startsWith("4")).reduce((sum, a) => sum + a[period], 0)).toBe(part.income);
    }
    expect(balance.profitYear).toBe(result.profit.year);
  }
}, 60_000);

test("profit moves to earlier years on the first of January", async () => {
  const [last, first] = [await report("2026-12-31"), await report("2027-01-01")];
  expect(last.balance.profitBefore).toBe(0);
  expect(last.balance.profitYear).not.toBe(0);
  expect(first.balance.profitBefore).toBe(last.balance.profitYear);
  // The penalty of half a percent on Rp20 million belongs to December alone.
  const penalty = (r: Reports) => r.result.accounts.find((a) => a.code === "4050");
  expect(penalty(last)).toMatchObject({ day: 0, month: 100_000, year: 100_000 });
  expect(penalty(first)).toMatchObject({ day: 0, month: 0, year: 0 });
});

test("a day that is not closed is never reported", async () => {
  expect((await report("2030-01-01")).date).toBe("2027-02-03");
  expect((await report("2020-01-01")).date).toBe(start);
  expect((await report(null)).date).toBe("2027-02-03");
  const [fresh] = [await createBankOn("2026-06-01", [1_000_000])];
  try {
    expect(await call(sql, fresh, "core.financial_reports(null)")).toEqual({ code: "no_closed_day" });
  } finally {
    await deleteBank(fresh);
  }
});

type Statement = {
  from: string; to: string; opening: number; closing: number; moneyIn: number; moneyOut: number; countIn: number; countOut: number;
  entries: { date: string; direction: string; amount: number; balance: number }[];
};
test("statements follow on from each other and end at the real balance", async () => {
  const [budi] = bank.accounts;
  expect(await call(sql, bank, `core.statement_months(${budi.id})`)).toEqual(["2027-01-01", "2026-12-01", "2026-11-01"]);
  let balance = 0;
  for (const month of ["2026-11-01", "2026-12-01", "2027-01-01"]) {
    const s = await call<Statement>(sql, bank, `core.statement(${budi.customer}, ${budi.id}, '${month}')`);
    expect(s.opening, month).toBe(balance);
    for (const entry of s.entries) {
      balance += entry.direction === "in" ? entry.amount : -entry.amount;
      expect(entry.balance).toBe(balance);
      expect(entry.date >= s.from && entry.date <= s.to).toBe(true);
    }
    expect(s.closing).toBe(balance);
    expect(s.opening + s.moneyIn - s.moneyOut).toBe(s.closing);
    expect(s.countIn + s.countOut).toBe(s.entries.length);
  }
  // Nothing moved in the first days of February.
  expect(balance).toBe((await balances(bank))[0]);
  // The account of another customer has no statement here.
  expect(await call(sql, bank, `coalesce(core.statement(${bank.accounts[1].customer}, ${budi.id}, '2026-12-01'), '{"code": "none"}')`)).toEqual({ code: "none" });
});
