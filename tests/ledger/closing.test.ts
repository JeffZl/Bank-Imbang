import { afterAll, expect, test } from "vitest";
import { balances, brokenChecks, call, connections, createBankOn, deleteBank, transfer, type Result, type TestBank } from "./bank";
import { sql } from "./project";

// Closing a business day: interest by hand, a stop at every step, and a year.
const banks: TestBank[] = [];
const db = connections(8);
afterAll(async () => {
  for (const bank of banks) await deleteBank(bank);
  await db.end();
});

async function bankOn(date: string, balances: number[]) {
  const bank = await createBankOn(date, balances);
  banks.push(bank);
  return bank;
}
const start = (bank: TestBank, until: string) => call(sql, bank, `core.start_closing('staff:1', '${until}')`);
const goOn = (bank: TestBank, seconds = 7) => call(sql, bank, `core.continue_closing(${seconds})::text`);
async function close(bank: TestBank, until: string) {
  expect(await start(bank, until)).toEqual({ code: "ok" });
  for (let i = 0; i < 60 && (await day(bank)).status !== "open"; i++) await goOn(bank);
}
const day = async (bank: TestBank) => {
  const [row] = await sql`select business_date::text as date, day_status as status from core.banks where id = ${bank.id}`;
  return row as unknown as { date: string; status: string };
};
const steps = async (bank: TestBank, date: string) =>
  Object.fromEntries((await sql`select step, status, result from core.eod_steps where bank_id = ${bank.id} and business_date = ${date}`)
    .map((row) => [row.step, row])) as Record<string, { status: string; result: Record<string, unknown> }>;

test("interest, tax, and fees match an example worked out by hand", async () => {
  const bank = await bankOn("2026-04-28", [36_500_000, 5_000_000, 55_000]);
  const [big, middle] = bank.accounts;
  await close(bank, "2026-04-28");
  // From the 29th, 3.650.000 is with the second customer.
  expect((await call(sql, bank, transfer("closing:hand:1", big.id, middle.number, 3_650_000))).code).toBe("ok");
  await close(bank, "2026-04-30");
  expect(await day(bank)).toEqual({ date: "2026-05-01", status: "open" });
  // 2% a year. First:  2.000 + 1.800 + 1.800 = 5.600, taxed 20% because the total is above 7,5 million.
  // Second: 5.000.000 x 2% / 365 + 2 x 8.650.000 x 2% / 365 = 273,97 + 947,95 = 1.221,9 so 1.221, taxed 244.
  // Third:  3 x 55.000 x 2% / 365 = 9,04 so 9, no tax, and no fee because it would go below 50.000.
  expect(await balances(bank)).toEqual([
    32_850_000 + 5_600 - 1_120 - 10_000,
    8_650_000 + 1_221 - 244 - 10_000,
    55_000 + 9,
  ]);
  expect((await steps(bank, "2026-04-30")).month_end.result).toEqual(
    { interest: 6_830, tax: 1_364, fees: 20_000, feesWaived: 1, rounding: expect.any(Number) });
  expect((await steps(bank, "2026-04-29")).month_end.result).toEqual({ skipped: true });
  expect(await brokenChecks(bank)).toEqual([]);
});

test("a frozen account is taxed on its interest but pays no fee, and an account that closed is paid elsewhere", async () => {
  const bank = await bankOn("2026-06-29", [36_500_000, 1_000_000]);
  const [frozen, leaving] = bank.accounts;
  await sql`update core.accounts set status = 'frozen' where bank_id = ${bank.id} and id = ${frozen.id}`;
  const second = await call<number>(sql, bank, `core.open_account(${leaving.customer}, 'savings')`);
  await close(bank, "2026-06-29");
  await call(sql, bank, `core.post_request('closing:leave:1', 'account_close', 'CLO', array[(null, ${leaving.id}, 'debit', 1000000),
    (null, ${second}, 'credit', 1000000)]::core.entry[], 'staff:1')`);
  expect(await call(sql, bank, `core.set_account_status(${leaving.id}, 'closed', 'test', 'staff:1')`)).toBe("ok");
  await close(bank, "2026-06-30");
  // 2 x 2.000 less 20%. Then 54 for one day in each account, both paid to the one that is left.
  expect(await balances(bank)).toEqual([36_503_200, 0, 1_000_000 + 54 + 54 - 10_000]);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("stopping at every step and going on gives the same result as no stop", async () => {
  const amounts = [40_000_000, 12_345_678, 9_000_000, 60_000];
  const [smooth, stopped] = [await bankOn("2026-07-30", amounts), await bankOn("2026-07-30", amounts)];
  await close(smooth, "2026-07-31");
  await start(stopped, "2026-07-31");
  const done = ["requests", "clearing", "payments", "interest", "month_end", "dormant", "books", "next_day"];
  for (const date of ["2026-07-30", "2026-07-31"]) {
    for (const step of done) {
      const before = await steps(stopped, date);
      // The server dies after the work and before the commit.
      await sql.unsafe(`begin; select set_config('app.bank_id', '${stopped.id}', true); set local role bank_api;
        select core.continue_closing(0); rollback;`);
      expect(await steps(stopped, date)).toEqual(before);
      await goOn(stopped, 0);
      expect(Object.keys(await steps(stopped, date)).sort()).toEqual(done.slice(0, done.indexOf(step) + 1).sort());
    }
  }
  const outcome = async (bank: TestBank) => ({
    day: await day(bank),
    balances: await balances(bank),
    totals: [...(await sql`select business_date::text, gl_code, debit, credit from core.gl_daily_totals where bank_id = ${bank.id} order by 1, 2`)],
    journals: [...(await sql`select kind, count(*)::int, sum(total) from core.journals where bank_id = ${bank.id} group by kind order by kind`)],
  });
  expect(await outcome(stopped)).toEqual(await outcome(smooth));
  expect(await brokenChecks(stopped)).toEqual([]);
});

test("books that do not match stop the day until they do", async () => {
  const bank = await bankOn("2026-08-12", [10_000_000, 2_000_000]);
  const [first, second] = bank.accounts;
  await sql`update core.account_balances set ledger = ledger + 1 where bank_id = ${bank.id} and account_id = ${first.id}`;
  await start(bank, "2026-08-12");
  await goOn(bank);
  expect(await day(bank)).toEqual({ date: "2026-08-12", status: "closing" });
  expect((await steps(bank, "2026-08-12")).books).toMatchObject({ status: "failed",
    result: { reason: "books_do_not_match", checks: ["balances_match_entries", "accounts_match_control"] } });
  await goOn(bank);
  expect((await day(bank)).status).toBe("closing");
  // Nobody can move money meanwhile, and nothing is lost by trying.
  expect((await call(sql, bank, transfer("closing:stopped:1", second.id, first.number, 1_000))).code).toBe("day_closing");
  await sql`update core.account_balances set ledger = ledger - 1 where bank_id = ${bank.id} and account_id = ${first.id}`;
  await goOn(bank);
  expect(await day(bank)).toEqual({ date: "2026-08-13", status: "open" });
  expect((await call(sql, bank, transfer("closing:stopped:2", second.id, first.number, 1_000))).code).toBe("ok");
  expect(await brokenChecks(bank)).toEqual([]);
});

test("transfers during a closing land on one day or the other, never in a closed one", async () => {
  const bank = await bankOn("2026-09-10", [50_000_000, 50_000_000, 50_000_000, 50_000_000]);
  const codes: string[] = [];
  let closing = true;
  const senders = Array.from({ length: 6 }, async (_, s) => {
    for (let i = 0; closing || i < 10; i++) {
      const [from, to] = [bank.accounts[(s + i) % 4], bank.accounts[(s + i + 1 + (i % 3)) % 4]];
      codes.push((await call<Result>(db, bank, transfer(`race:${s}:${i}`, from.id, to.number, 1_000))).code);
    }
  });
  for (const date of ["2026-09-10", "2026-09-11", "2026-09-12"]) {
    while ((await start(bank, date)).code !== "ok");
    while ((await day(bank)).status !== "open") await goOn(bank, 0);
  }
  closing = false;
  await Promise.all(senders);
  expect(new Set(codes)).toEqual(new Set(["ok", "day_closing"]));
  expect(await day(bank)).toEqual({ date: "2026-09-13", status: "open" });
  // "closed_days_match" is among these: no entry was added to a day after its totals.
  expect(await brokenChecks(bank)).toEqual([]);
});

test("an account without activity for 180 days goes to sleep", async () => {
  const bank = await bankOn("2026-02-01", [3_000_000, 3_000_000]);
  const [quiet, busy] = bank.accounts;
  await sql`update core.accounts set opened_on = '2025-08-01' where bank_id = ${bank.id}`;
  // The setup's cash entries are activity, so the clock starts on 1 February.
  await sql`update core.settings set value = '3' where bank_id = ${bank.id} and key = 'dormant_days'`;
  await close(bank, "2026-02-02");
  expect((await call(sql, bank, `core.transfer_internal('closing:awake:1', ${busy.id}, '${quiet.number}', 5000, '', 'customer:${busy.customer}')`)).code).toBe("ok");
  await close(bank, "2026-02-04");
  const status = async () => (await sql`select status from core.accounts where bank_id = ${bank.id} order by id`).map((a) => a.status);
  // Money from someone else did not count, sending did.
  expect(await status()).toEqual(["dormant", "active"]);
  expect((await call(sql, bank, transfer("closing:asleep:1", quiet.id, busy.number, 1_000))).code).toBe("account_not_active");
});

test("a year of random days ends with balanced books, and every payout matches a second calculation", async () => {
  const bank = await bankOn("2027-01-01", [80_000_000, 7_400_000, 7_600_000, 1_200_000, 65_000, 25_000_000]);
  const ids = bank.accounts.map((a) => a.id);
  for (let month = 1; month <= 12; month++) {
    await sql.unsafe(`do $$
      declare v_ids bigint[] := '{${ids.join(",")}}'; v_number text; v_day date; v_end date := (date '2027-${String(month).padStart(2, "0")}-01' + interval '1 month - 1 day')::date;
      begin
        perform set_config('app.bank_id', '${bank.id}', true); perform setseed(0.${month + 10}); set local role bank_api;
        loop
          select business_date into v_day from core.banks where id = '${bank.id}'; exit when v_day > v_end;
          for k in 1 .. floor(random() * 4)::int loop
            v_number := (array['${bank.accounts.map((a) => a.number).join("','")}'])[1 + floor(random() * 6)::int];
            perform core.transfer_internal('year:' || v_day || ':' || k, v_ids[1 + floor(random() * 6)::int], v_number,
              (1 + floor(random() ^ 3 * 4000000))::bigint, '', 'system');
          end loop;
          assert core.start_closing('staff:1', v_day) ->> 'code' = 'ok';
          perform core.continue_closing(60);
        end loop;
      end $$`);
  }
  expect(await day(bank)).toEqual({ date: "2028-01-01", status: "open" });
  expect(await brokenChecks(bank)).toEqual([]);

  // The same year again from the entries alone, in whole numbers.
  const lines = await sql`select l.account_id::int as account, l.business_date::text as date, j.kind, l.side, l.amount
    from core.journal_lines as l join core.journals as j on j.bank_id = l.bank_id and j.id = l.journal_id
    where l.bank_id = ${bank.id} and l.account_id is not null order by l.id`;
  const balance = new Map(ids.map((id) => [id, 0n]));
  const accrued = new Map(ids.map((id) => [id, 0n]));
  const [paid, expected]: Record<string, bigint>[] = [{}, {}];
  let at = 0;
  for (let date = new Date("2027-01-01T00:00:00Z"); date.getUTCFullYear() === 2027; date.setUTCDate(date.getUTCDate() + 1)) {
    const today = date.toISOString().slice(0, 10);
    const later = [];
    for (; at < lines.length && lines[at].date <= today; at++) {
      const line = lines[at];
      if (["interest", "account_fee"].includes(line.kind)) later.push(line);
      else balance.set(line.account, balance.get(line.account)! + BigInt(line.amount) * (line.side === "credit" ? 1n : -1n));
    }
    for (const id of ids) accrued.set(id, accrued.get(id)! + balance.get(id)! * 2n);
    if (new Date(date.getTime() + 86_400_000).getUTCDate() === 1) {
      for (const id of ids) {
        const gross = accrued.get(id)! / 36_500n;
        if (gross > 0n) expected[`${today} ${id}`] = gross - (balance.get(id)! > 7_500_000n ? gross / 5n : 0n);
        accrued.set(id, 0n);
      }
    }
    for (const line of later) {
      const amount = BigInt(line.amount) * (line.side === "credit" ? 1n : -1n);
      if (line.kind === "interest") paid[`${today} ${line.account}`] = (paid[`${today} ${line.account}`] ?? 0n) + amount;
      balance.set(line.account, balance.get(line.account)! + amount);
    }
  }
  expect(Object.keys(expected).length).toBeGreaterThan(60);
  expect(paid).toEqual(expected);
  expect(ids.map((id) => Number(balance.get(id)))).toEqual(await balances(bank));
});
