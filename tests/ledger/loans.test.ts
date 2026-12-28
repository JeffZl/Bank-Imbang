import { afterAll, expect, test } from "vitest";
import { balances, brokenChecks, call, connections, createBankOn, deleteBank, transfer, type Result, type TestBank } from "./bank";
import { sql } from "./project";

// Loans: schedules, applying, paying on time, early, late, and never.
const banks: TestBank[] = [];
const db = connections(6);
afterAll(async () => {
  for (const bank of banks) await deleteBank(bank);
  await db.end();
});

type Owed = { number: number; principal: number; interest: number; lateFee: number; total: number; mayPay: boolean; dueOn: string };
type Row = { number: number; dueOn: string; principal: number; interest: number; lateFee: number; balance: number; status: string; paidOn: string | null };
type Loan = { id: number; status: string; paid: number; daysLate: number; installment: number; principalLeft: number; next: Owed; payoff: Owed;
  schedule: Row[]; writtenOff: number | null };
type Reply = Result & { applicationId?: number; requestId?: number; status?: string; reason?: string };

async function bankOn(date: string, amounts: number[]) {
  const bank = await createBankOn(date, amounts);
  banks.push(bank);
  return bank;
}
const apply = (bank: TestBank, key: string, who: number, amount: number, months: number, income = 40_000_000, debts = 0) => call<Reply>(sql, bank,
  `core.apply_for_loan('loans:${key}', ${bank.accounts[who].customer}, ${bank.accounts[who].id}, ${amount}, ${months}, 'home', ${income}, ${debts})`);
const review = (bank: TestBank, id: number, send = true) => call<Reply>(sql, bank, `core.review_application(${id}, ${send}, 'Catatan', 1)`);
const decide = (bank: TestBank, id: number, approve = true, on = sql) =>
  call<Reply>(on, bank, `core.decide_request(${id}, ${approve}, 'Alasan', 2)`);
/** From the application to the money, through both people. */
async function lend(bank: TestBank, key: string, who: number, amount: number, months: number) {
  const { applicationId } = await apply(bank, key, who, amount, months);
  const { requestId } = await review(bank, applicationId!);
  expect(await decide(bank, requestId!)).toMatchObject({ code: "ok", status: "approved" });
}
const loans = (bank: TestBank, who = 0) => call<Loan[]>(sql, bank, `core.loans_of(${bank.accounts[who].customer}, true)`);
const pay = (bank: TestBank, key: string, who: number, loan: number, all: boolean, total: number, on = sql) => call<Reply>(on, bank,
  `core.pay_loan('loans:${key}', ${bank.accounts[who].customer}, ${loan}, ${bank.accounts[who].id}, ${all}, ${total})`);
const day = async (bank: TestBank) => (await sql`select business_date::text as date from core.banks where id = ${bank.id}`)[0].date as string;
const plus = (date: string, days: number) => new Date(Date.parse(date) + days * 86_400_000).toISOString().slice(0, 10);
const closing = async (bank: TestBank) => (await sql`select 1 from core.banks where id = ${bank.id} and day_status = 'closing'`).length > 0;
/** Closes every day up to and including this one. */
async function close(bank: TestBank, until: string) {
  while ((await day(bank)) <= until) {
    const next = [until, plus(await day(bank), 20)].sort()[0];
    expect(await call(sql, bank, `core.start_closing('staff:1', '${next}')`)).toEqual({ code: "ok" });
    for (let i = 0; i < 60 && (await closing(bank)); i++) await call(sql, bank, "core.continue_closing(7)::text");
    expect(await closing(bank)).toBe(false);
  }
}
/** What a ledger account holds, as a debit. */
const book = async (bank: TestBank, code: string) => Number((await sql`select coalesce(sum(case side when 'debit' then amount else -amount end), 0) as total
  from core.journal_lines where bank_id = ${bank.id} and gl_code = ${code}`)[0].total);

/** The schedule once more, in whole numbers only: 12% a year is 1% a month. */
function plan(amount: bigint, months: number) {
  const scale = 10n ** 40n;
  let growth = scale;
  for (let i = 0; i < months; i++) growth = (growth * 101n) / 100n;
  const installment = (amount * growth) / (100n * (growth - scale));
  const rows: { principal: bigint; interest: bigint }[] = [];
  let balance = amount;
  for (let i = 1; i <= months; i++) {
    const interest = balance / 100n;
    const principal = i === months ? balance : installment - interest;
    balance -= principal;
    rows.push({ principal, interest });
  }
  return { installment, rows };
}

test("thousands of schedules add up to the rupiah and match a second calculation", async () => {
  const cases = Array.from({ length: 4_000 }, (_, i) => ({ amount: 5_000_000 + Math.floor(Math.random() * 195_000_001), months: [6, 12, 24, 36][i % 4] }));
  cases.push({ amount: 5_000_000, months: 36 }, { amount: 200_000_000, months: 36 }, { amount: 5_000_001, months: 6 });
  const found = await sql`
    select c.n::int as n, sum(p.principal)::text as principal, sum(p.interest)::text as interest, max(p.principal + p.interest) filter (where p.number = 1)::text as first,
      max(p.principal + p.interest) filter (where p.number = c.months)::text as last, min(p.principal)::text as least, min(p.balance)::text as rest,
      count(distinct p.principal + p.interest) filter (where p.number < c.months)::int as amounts
    from unnest(${cases.map((c) => c.amount)}::bigint[], ${cases.map((c) => c.months)}::int[]) with ordinality as c (amount, months, n),
      core.loan_plan(c.amount, c.months, 0.12, '2026-01-31') as p group by c.n order by c.n`;
  const wrong = found.filter((row) => {
    const { amount, months } = cases[row.n - 1];
    const { installment, rows } = plan(BigInt(amount), months);
    const last = rows.at(-1)!;
    return row.principal !== String(amount) || row.interest !== String(rows.reduce((sum, r) => sum + r.interest, 0n)) || row.first !== String(installment)
      || row.last !== String(last.principal + last.interest) || Number(row.least) <= 0 || row.rest !== "0" || row.amounts !== 1
      // The last one differs by a few rupiah only, up or down.
      || last.principal + last.interest < installment - BigInt(2 * months) || last.principal + last.interest > installment + BigInt(2 * months);
  });
  expect(found).toHaveLength(cases.length);
  expect(wrong.map((row) => cases[row.n - 1])).toEqual([]);
});

test("a loan paid on time matches the example worked out by hand", async () => {
  const bank = await bankOn("2026-01-31", [20_000_000]);
  await lend(bank, "hand", 0, 12_000_000, 12);
  expect(await balances(bank)).toEqual([32_000_000]);
  const [loan] = await loans(bank);
  expect(loan).toMatchObject({ installment: 1_066_185, paid: 0, daysLate: 0 });
  expect(loan.schedule.map((s) => s.dueOn).slice(0, 4)).toEqual(["2026-02-28", "2026-03-31", "2026-04-30", "2026-05-31"]);
  expect(loan.schedule[0]).toMatchObject({ principal: 946_185, interest: 120_000, balance: 11_053_815, status: "next" });
  expect(loan.schedule[11]).toMatchObject({ principal: 1_055_631, interest: 10_556, balance: 0 });
  // 28 days for Rp120.000: the first closing brings in 4.285, and the last one completes it.
  await close(bank, "2026-01-31");
  expect(await book(bank, "1310")).toBe(4_285);
  await close(bank, "2026-02-27");
  expect(await book(bank, "1310")).toBe(120_000);
  expect(await book(bank, "4030")).toBe(-120_000);
  await close(bank, "2026-02-28");
  expect(await book(bank, "1210")).toBe(11_053_815);
  await close(bank, "2027-01-31");
  expect((await loans(bank))[0]).toMatchObject({ status: "paid", paid: 12, principalLeft: 0 });
  expect([await book(bank, "1210"), await book(bank, "1310"), await book(bank, "4030")]).toEqual([0, 0, -794_222]);
  expect(await brokenChecks(bank)).toEqual([]);
  // A whole year of closings takes almost a minute.
}, 180_000);

test("an application passes two people, and every rule is asked again before the money moves", async () => {
  const bank = await bankOn("2026-05-04", [10_000_000, 10_000_000]);
  expect(await apply(bank, "no:small", 0, 4_999_999, 12)).toMatchObject({ code: "amount_too_small", minimum: 5_000_000 });
  expect((await apply(bank, "no:large", 0, 200_000_001, 12)).code).toBe("amount_too_large");
  expect((await apply(bank, "no:term", 0, 10_000_000, 7)).code).toBe("invalid_term");
  expect((await apply(bank, "no:income", 0, 10_000_000, 12, 7_777_777)).code).toBe("invalid_income");
  // Rp3 million of income carries Rp1.050.000 a month. This one costs Rp1.066.185.
  const high = await apply(bank, "high", 0, 12_000_000, 12, 3_000_000);
  expect((await review(bank, high.applicationId!)).code).toBe("ratio_too_high");
  expect((await apply(bank, "high:2", 0, 12_000_000, 12)).code).toBe("already_applied");
  expect((await review(bank, high.applicationId!, false)).code).toBe("ok");
  expect((await review(bank, high.applicationId!)).code).toBe("already_decided");

  // Frozen between the officer and the supervisor: it goes back to the officer, and nothing was paid.
  const second = await apply(bank, "second", 0, 12_000_000, 12);
  const first = await review(bank, second.applicationId!);
  // Nobody approves their own request.
  expect((await call(sql, bank, `core.decide_request(${first.requestId}, true, null, 1)`)).code).toBe("own_request");
  const status = (value: string) => sql`update core.accounts set status = ${value} where bank_id = ${bank.id} and id = ${bank.accounts[0].id}`;
  await status("frozen");
  expect(await decide(bank, first.requestId!)).toMatchObject({ status: "failed", reason: "account_not_active" });
  expect((await sql`select status, returned from core.loan_applications where bank_id = ${bank.id} and id = ${second.applicationId!}`)[0])
    .toEqual({ status: "review", returned: "account_not_active" });
  await status("active");
  // Nobody decided before the day closed: back to the officer again.
  await review(bank, second.applicationId!);
  await close(bank, "2026-05-04");
  expect((await sql`select status, returned from core.loan_applications where bank_id = ${bank.id} and id = ${second.applicationId!}`)[0])
    .toEqual({ status: "review", returned: "no_decision" });
  const third = await review(bank, second.applicationId!);
  expect((await decide(bank, third.requestId!, false)).status).toBe("rejected");
  expect(await loans(bank)).toEqual([]);
  expect(await balances(bank)).toEqual([10_000_000, 10_000_000]);

  // Two approvals at the same moment pay once.
  const last = await apply(bank, "last", 0, 5_000_000, 6);
  const { requestId } = await review(bank, last.applicationId!);
  const answers = await Promise.all([decide(bank, requestId!, true, db), decide(bank, requestId!, true, db)]);
  expect(answers.map((a) => a.journalId)).toEqual([answers[0].journalId, answers[0].journalId]);
  expect(await loans(bank)).toHaveLength(1);
  await lend(bank, "two", 0, 5_000_000, 6);
  expect((await apply(bank, "three", 0, 5_000_000, 6)).code).toBe("too_many_loans");
  expect(await brokenChecks(bank)).toEqual([]);
}, 60_000);

test("late installments cost a fee after three days, and are taken as soon as there is money", async () => {
  const bank = await bankOn("2026-03-10", [100_000, 50_000_000]);
  const [poor, rich] = bank.accounts;
  await lend(bank, "late", 0, 12_000_000, 12);
  expect((await call(sql, bank, transfer("loans:spent", poor.id, rich.number, 12_000_000))).code).toBe("ok");
  await close(bank, "2026-04-10");
  let [loan] = await loans(bank);
  expect(loan).toMatchObject({ daysLate: 1, paid: 0 });
  expect(loan.schedule[0]).toMatchObject({ status: "late", lateFee: 0 });
  await close(bank, "2026-04-13");
  expect((await loans(bank))[0].next.lateFee).toBe(0);
  await close(bank, "2026-04-14");
  [loan] = await loans(bank);
  expect(loan.next).toMatchObject({ number: 1, principal: 946_185, interest: 120_000, lateFee: 50_000, total: 1_116_185 });
  // Someone who is late gets no second loan.
  expect((await apply(bank, "more", 0, 5_000_000, 6)).code).toBe("loan_overdue");
  // One rupiah is not enough for a part of it.
  await close(bank, "2026-04-20");
  expect((await loans(bank))[0].schedule[0].lateFee).toBe(50_000);
  expect((await call(sql, bank, transfer("loans:help", rich.id, poor.number, 1_200_000))).code).toBe("ok");
  await close(bank, "2026-04-21");
  [loan] = await loans(bank);
  expect(loan).toMatchObject({ daysLate: 0, paid: 1 });
  expect(await book(bank, "4060")).toBe(-50_000);
  expect(await brokenChecks(bank)).toEqual([]);
}, 60_000);

test("an account that the bank froze is late without a fee", async () => {
  const bank = await bankOn("2026-03-10", [30_000_000]);
  await lend(bank, "frozen", 0, 12_000_000, 12);
  const status = (value: string) => sql`update core.accounts set status = ${value} where bank_id = ${bank.id}`;
  await status("frozen");
  await close(bank, "2026-04-25");
  const [loan] = await loans(bank);
  expect(loan).toMatchObject({ daysLate: 16 });
  expect(loan.next.lateFee).toBe(0);
  expect((await pay(bank, "frozen:pay", 0, loan.id, false, loan.next.total)).code).toBe("account_not_active");
  await status("active");
  await close(bank, "2026-04-26");
  expect((await loans(bank))[0]).toMatchObject({ daysLate: 0, paid: 1 });
  expect(await book(bank, "4060")).toBe(0);
  expect(await brokenChecks(bank)).toEqual([]);
}, 60_000);

test("paying early: the next installment in full, or everything with the interest of the days until then", async () => {
  const bank = await bankOn("2026-06-15", [60_000_000, 5_000_000]);
  await lend(bank, "early", 0, 24_000_000, 24);
  let [loan] = await loans(bank);
  expect(loan.payoff).toMatchObject({ principal: 24_000_000, interest: 0 });
  // The first one, two weeks before its day. Its interest is owed as a whole.
  await close(bank, "2026-06-30");
  [loan] = await loans(bank);
  expect((await pay(bank, "early:wrong", 0, loan.id, false, loan.next.total - 1)).code).toBe("amount_changed");
  expect((await pay(bank, "early:theirs", 1, loan.id, false, loan.next.total)).code).toBe("loan_not_found");
  expect((await pay(bank, "early:1", 0, loan.id, false, loan.next.total)).code).toBe("ok");
  expect(await book(bank, "4030")).toBe(-240_000);
  expect(await brokenChecks(bank)).toEqual([]);
  [loan] = await loans(bank);
  expect(loan.next).toMatchObject({ number: 2, mayPay: false });
  expect((await pay(bank, "early:2", 0, loan.id, false, loan.next.total)).code).toBe("too_early");
  // The closing on its day finds it paid already.
  await close(bank, "2026-07-15");
  expect((await loans(bank))[0].paid).toBe(1);

  // Everything, on several days, against a second calculation.
  const { rows } = plan(24_000_000n, 24);
  for (const [date, passed] of [["2026-07-20", 5n], ["2026-08-10", 26n], ["2026-08-14", 30n]] as const) {
    await close(bank, plus(date, -1));
    const [{ payoff }] = await loans(bank);
    const principal = rows.slice(1).reduce((sum, r) => sum + r.principal, 0n);
    expect(payoff, date).toMatchObject({ principal: Number(principal), interest: Number((rows[1].interest * passed) / 31n), lateFee: 0 });
  }
  const before = (await balances(bank))[0];
  [loan] = await loans(bank);
  const { total } = loan.payoff;
  // Two taps with one key and a third with another: paid once.
  const answers = await Promise.all([pay(bank, "off:a", 0, loan.id, true, total, db), pay(bank, "off:a", 0, loan.id, true, total, db),
    pay(bank, "off:b", 0, loan.id, true, total, db)]);
  expect(answers[1]).toEqual(answers[0]);
  expect([answers[0].code, answers[2].code].sort()).toEqual(["loan_ended", "ok"]);
  expect((await balances(bank))[0]).toBe(before - total);
  expect((await loans(bank))[0]).toMatchObject({ status: "paid", paid: 24 });
  expect([await book(bank, "1210"), await book(bank, "1310")]).toEqual([0, 0]);
  expect(await brokenChecks(bank)).toEqual([]);
}, 90_000);

test("a payment that races the closing is taken once", async () => {
  const bank = await bankOn("2026-02-10", Array.from({ length: 5 }, () => 9_000_000));
  for (let i = 0; i < 5; i++) await lend(bank, `race:${i}`, i, 6_000_000, 6);
  await close(bank, "2026-03-09");
  const all = await Promise.all(bank.accounts.map(async (_, i) => (await loans(bank, i))[0]));
  const payments = all.map((loan, i) => pay(bank, `race:pay:${i}`, i, loan.id, false, loan.next.total, db));
  const closed = close(bank, "2026-03-10");
  const codes = (await Promise.all(payments)).map((p) => p.code);
  await closed;
  expect(codes.every((code) => ["ok", "day_closing"].includes(code)), codes.join()).toBe(true);
  for (let i = 0; i < 5; i++) expect((await loans(bank, i))[0].paid).toBe(1);
  expect(await brokenChecks(bank)).toEqual([]);
}, 60_000);

test("stopping at every step of a day with installments changes nothing", async () => {
  const make = async () => {
    const bank = await bankOn("2026-07-31", [40_000_000, 100_000, 9_000_000]);
    await lend(bank, "stop:a", 0, 20_000_000, 12);
    await lend(bank, "stop:b", 1, 8_000_000, 6);
    expect((await call(sql, bank, transfer("loans:stop", bank.accounts[1].id, bank.accounts[2].number, 8_000_000))).code).toBe("ok");
    await close(bank, "2026-08-30");
    return bank;
  };
  const smooth = await make();
  const stopped = await make();
  await close(smooth, "2026-08-31");
  await call(sql, stopped, "core.start_closing('staff:1', '2026-08-31')");
  for (let i = 0; i < 8; i++) {
    await sql.unsafe(`begin; select set_config('app.bank_id', '${stopped.id}', true); set local role bank_api;
      select core.continue_closing(0); rollback;`);
    await call(sql, stopped, "core.continue_closing(0)::text");
  }
  const outcome = async (bank: TestBank) => ({
    day: await day(bank), balances: await balances(bank),
    loans: [...(await sql`select number, accrued, missed, late_fee, payment_id is not null as paid from core.loan_schedule where bank_id = ${bank.id} order by loan_id, number`)],
    journals: [...(await sql`select kind, count(*)::int, sum(total) from core.journals where bank_id = ${bank.id} group by kind order by kind`)],
  });
  const result = await outcome(stopped);
  expect(result).toEqual(await outcome(smooth));
  expect(result.day).toBe("2026-09-01");
  expect(result.loans.filter((row) => row.paid)).toHaveLength(1);
  expect(await brokenChecks(stopped)).toEqual([]);
}, 120_000);

test("an account that pays a loan stays open and never goes to sleep", async () => {
  const bank = await bankOn("2026-05-04", [90_000_000, 90_000_000]);
  await lend(bank, "keep", 0, 6_000_000, 12);
  await call(sql, bank, `core.open_account(${bank.accounts[0].customer}, 'savings')`);
  expect((await call(sql, bank, `core.request_closing('loans:close', ${bank.accounts[0].id}, 'x', 'staff:1')`)).code).toBe("pays_loan");
  await close(bank, "2026-11-10");
  const states = await sql`select id, status from core.accounts where bank_id = ${bank.id} order by id`;
  expect(states.slice(0, 2).map((row) => row.status)).toEqual(["active", "dormant"]);
}, 90_000);

test("a loan that is never paid stops earning after 90 days and can be written off", async () => {
  const bank = await bankOn("2026-01-15", [100_000, 5_000_000]);
  const [gone, other] = bank.accounts;
  await lend(bank, "gone", 0, 12_000_000, 12);
  expect((await call(sql, bank, transfer("loans:gone:spent", gone.id, other.number, 12_000_000))).code).toBe("ok");
  // Due on 15 February, so 90 days late on 16 May.
  await close(bank, "2026-05-15");
  const [{ id }] = await loans(bank);
  const writeOff = () => call<Reply>(sql, bank, `core.request_write_off(${id}, 'Tidak dapat dihubungi', 1)`);
  expect((await loans(bank))[0].daysLate).toBe(90);
  expect((await writeOff()).code).toBe("not_late_enough");
  await close(bank, "2026-05-16");
  const earned = await book(bank, "1310");
  await close(bank, "2026-05-31");
  expect(await book(bank, "1310")).toBe(earned);
  const [loan] = await loans(bank);
  // The customer owes the interest of those days all the same.
  expect(loan.payoff.interest).toBeGreaterThan(earned);
  expect(loan.schedule.filter((s) => s.lateFee > 0)).toHaveLength(4);
  expect(await brokenChecks(bank)).toEqual([]);

  const { requestId } = await writeOff();
  expect((await writeOff()).code).toBe("already_requested");
  expect((await decide(bank, requestId!)).status).toBe("approved");
  expect((await loans(bank))[0]).toMatchObject({ status: "written_off", writtenOff: 12_000_000 + earned });
  expect([await book(bank, "1210"), await book(bank, "1310"), await book(bank, "5030")]).toEqual([0, 0, 12_000_000 + earned]);
  expect((await apply(bank, "gone:again", 0, 5_000_000, 6)).code).toBe("loan_overdue");
  await close(bank, "2026-06-20");
  expect(await brokenChecks(bank)).toEqual([]);
}, 90_000);

test("a year of loans, payments, and missed ones ends with balanced books and the interest of a second calculation", async () => {
  const bank = await bankOn("2027-01-05", [80_000_000, 60_000_000, 45_000_000, 9_000_000]);
  await lend(bank, "year:0", 0, 50_000_000, 12);
  await lend(bank, "year:1", 1, 33_333_333, 24);
  await lend(bank, "year:2", 2, 17_654_321, 6);
  await lend(bank, "year:3", 3, 10_000_001, 36);
  let paidOff = 0n;
  for (let month = 1; month <= 12; month++) {
    await close(bank, new Date(Date.UTC(2027, month - 1, 20)).toISOString().slice(0, 10));
    // One customer pays the next installment early every third month.
    if (month % 3 === 0) {
      const [loan] = await loans(bank, 1);
      expect((await pay(bank, `year:early:${month}`, 1, loan.id, false, loan.next.total)).code).toBe("ok");
    }
    // Another settles everything in August.
    if (month === 8) {
      const [loan] = await loans(bank, 3);
      paidOff = BigInt(loan.payoff.interest);
      expect((await pay(bank, "year:off", 3, loan.id, true, loan.payoff.total)).code).toBe("ok");
    }
  }
  await close(bank, "2028-01-05");
  expect(await brokenChecks(bank)).toEqual([]);
  const all = await Promise.all([0, 1, 2, 3].map(async (who) => (await loans(bank, who))[0]));
  expect(all.map((loan) => [loan.status, loan.paid])).toEqual([["paid", 12], ["running", 12], ["paid", 6], ["paid", 36]]);

  const interest = (amount: bigint, months: number, count: number) => plan(amount, months).rows.slice(0, count).reduce((sum, r) => sum + r.interest, 0n);
  const unpaid = plan(33_333_333n, 24).rows[12].interest / 31n;
  // Installments 1 to 7 of the last loan, then 16 of 31 days of the eighth.
  const last = plan(10_000_001n, 36).rows;
  expect(paidOff).toBe((last[7].interest * 16n) / 31n);
  const expected = interest(50_000_000n, 12, 12) + interest(33_333_333n, 24, 12) + interest(17_654_321n, 6, 6)
    + last.slice(0, 7).reduce((sum, r) => sum + r.interest, 0n) + paidOff + unpaid;
  expect(await book(bank, "4030")).toBe(-Number(expected));
  expect(await book(bank, "1210")).toBe(Number(plan(33_333_333n, 24).rows.slice(12).reduce((sum, r) => sum + r.principal, 0n)));
}, 180_000);
