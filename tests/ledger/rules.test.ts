import type postgres from "postgres";
import { afterAll, beforeAll, expect, test } from "vitest";
import { balances, brokenChecks, call, createBank, deleteBank, transfer, type TestBank } from "./bank";
import { sql } from "./project";

let bank: TestBank;
beforeAll(async () => {
  bank = await createBank(6, 60_000_000);
});
afterAll(async () => {
  await deleteBank(bank);
  await sql.end();
});

const undo = new Error("undo");

/** Runs statements in this bank with a role's rights, then always rolls back. */
async function attempt(role: string, body: (tx: postgres.TransactionSql) => Promise<unknown>) {
  try {
    await sql.begin(async (tx) => {
      await tx`select set_config('app.bank_id', ${bank.id}, true)`;
      await tx.unsafe(`set local role ${role}`);
      await body(tx);
      throw undo;
    });
  } catch (error) {
    if (error !== undo) throw error;
  }
}

test("each refusal has its own code and moves nothing", async () => {
  const [a, b] = bank.accounts;
  const before = await balances(bank);
  const cases: [string, number, string, number | string][] = [
    ["invalid_amount", a.id, b.number, 0],
    ["invalid_amount", a.id, b.number, -5_000],
    ["invalid_amount", a.id, b.number, "null"],
    ["account_not_found", 999_999_999, b.number, 1_000],
    ["recipient_not_found", a.id, "1000000000", 1_000],
    ["same_account", a.id, a.number, 1_000],
    ["daily_limit", a.id, b.number, 100_000_001],
  ];
  for (const [i, [code, from, to, amount]] of cases.entries()) {
    const result = await call(sql, bank, transfer(`refusal:${i}`, from, to, amount as number));
    expect(result, `case ${i}`).toMatchObject({ code });
  }
  expect(await balances(bank)).toEqual(before);
});

test("a refusal is final for its key, and a key never serves another request", async () => {
  const [a, b] = bank.accounts;
  const refused = transfer("final-key", a.id, "1000000000", 1_000);
  expect(await call(sql, bank, refused)).toEqual({ code: "recipient_not_found" });
  expect(await call(sql, bank, refused)).toEqual({ code: "recipient_not_found" });
  expect(await call(sql, bank, transfer("final-key", a.id, b.number, 1_000))).toEqual({ code: "key_reused" });
});

test("a frozen account can receive but not send, and its money can be taken back", async () => {
  const [, , from, frozen] = bank.accounts;
  const sent = await call(sql, bank, transfer("before-freeze", from.id, frozen.number, 500_000));
  expect(await call(sql, bank, `core.set_account_status(${frozen.id}, 'frozen', 'test', 'staff:1')`)).toBe("ok");
  expect(await call(sql, bank, transfer("to-frozen", from.id, frozen.number, 1_000))).toMatchObject({ code: "ok" });
  expect(await call(sql, bank, transfer("from-frozen", frozen.id, from.number, 1_000))).toEqual({
    code: "account_not_active",
  });
  expect(
    await call(sql, bank, `core.reverse_journal('undo-freeze', ${sent.journalId}, 'fraud', 'staff:1', 'staff:2')`),
  ).toMatchObject({ code: "ok" });
  const [{ status }] = await sql`select status from core.transfers where bank_id = ${bank.id} and id = ${sent.transferId!}`;
  expect(status).toBe("returned");
});

test("a reversal is refused once the money is spent", async () => {
  const [, , , , a, b] = bank.accounts;
  const sent = await call(sql, bank, transfer("spent:in", a.id, b.number, 10_000_000));
  await call(sql, bank, `core.post_request('spent:out', 'cash_withdrawal', 'WDR', array[
    (null, ${b.id}, 'debit', 65000000), ('1020', null, 'credit', 65000000)]::core.entry[], 'staff:1')`);
  expect(
    await call(sql, bank, `core.reverse_journal('spent:undo', ${sent.journalId}, 'x', 'staff:1', 'staff:2')`),
  ).toEqual({ code: "insufficient_funds" });
});

test("held money cannot be spent, and a hold ends only once", async () => {
  const [a, b] = bank.accounts;
  const [before] = await balances(bank);
  const hold = await call<{ code: string; hold_id: number }>(
    sql, bank, `(select h from core.place_hold(${a.id}, ${before - 60_000}, 'test') as h)`);
  expect(hold.code).toBe("ok");
  expect(await call(sql, bank, transfer("held:1xx", a.id, b.number, 20_000))).toEqual({ code: "insufficient_funds" });
  expect(await call(sql, bank, `core.end_hold(${hold.hold_id}, 'released')`)).toBe(true);
  expect(await call(sql, bank, `core.end_hold(${hold.hold_id}, 'released')`)).toBe(false);
  expect(await call(sql, bank, transfer("held:2xx", a.id, b.number, 20_000))).toMatchObject({ code: "ok" });
});

test("nobody can change or delete posted entries, not even the table owner", async () => {
  for (const role of ["bank_api", "bank_admin", "postgres"]) {
    for (const table of ["journals", "journal_lines", "audit_logs"]) {
      const refused = /append-only|permission denied/;
      await expect(attempt(role, (tx) => tx.unsafe(`delete from core.${table} where bank_id = '${bank.id}'`))).rejects.toThrow(refused);
      await expect(attempt(role, (tx) => tx.unsafe(`update core.${table} set bank_id = bank_id where bank_id = '${bank.id}'`))).rejects.toThrow(refused);
    }
  }
});

test("the database refuses unbalanced journals and later additions", async () => {
  const addLines = (lines: string) => (tx: postgres.TransactionSql) =>
    tx.unsafe(`insert into core.journal_lines (bank_id, journal_id, gl_code, side, amount, business_date)
      select j.bank_id, j.id, v.gl, v.side, v.amount, j.business_date
      from (select * from core.journals where bank_id = '${bank.id}' order by id limit 1) as j,
        (values ${lines}) as v (gl, side, amount);
      set constraints all immediate`);
  await expect(attempt("bank_api", addLines("('1010', 'debit', 5)"))).rejects.toThrow("does not balance");
  await expect(attempt("bank_api", addLines("('1010', 'debit', 5), ('3010', 'credit', 5)"))).rejects.toThrow("does not balance");
});

test("the book checks notice books that are wrong", async () => {
  expect(await brokenChecks(bank)).toEqual([]);
  const failing = async (tx: postgres.TransactionSql) =>
    (await tx`select check_key from core.check_books() where not ok`).map((row) => row.check_key);

  await attempt("postgres", async (tx) => {
    await tx`update core.account_balances set ledger = ledger + 1 where bank_id = ${bank.id} and account_id = ${bank.accounts[0].id}`;
    expect(await failing(tx)).toEqual(["balances_match_entries", "accounts_match_control"]);
  });
  await attempt("postgres", async (tx) => {
    await tx`update core.account_balances set held = held + 1 where bank_id = ${bank.id} and account_id = ${bank.accounts[0].id}`;
    expect(await failing(tx)).toEqual(["holds_match"]);
  });
  // Two errors that cancel out in the totals must still be found.
  await attempt("postgres", async (tx) => {
    const [a, b] = bank.accounts;
    await tx`update core.account_balances set ledger = ledger + case account_id when ${a.id} then 1 else -1 end
      where bank_id = ${bank.id} and account_id in (${a.id}, ${b.id})`;
    expect(await failing(tx)).toEqual(["balances_match_entries"]);
  });
  // The deferred check has not run yet, so the book check sees the bad journal.
  await attempt("postgres", async (tx) => {
    await tx`insert into core.journal_lines (bank_id, journal_id, gl_code, side, amount, business_date)
      select bank_id, id, '1010', 'debit', 5, business_date from core.journals where bank_id = ${bank.id} order by id limit 1`;
    expect(await failing(tx)).toEqual(["journals_balance", "accounting_equation"]);
  });
});

test("account numbers catch typing mistakes", async () => {
  const number = bank.accounts[0].number;
  const [{ wrong, swapped }] = await sql`
    select count(*) filter (where core.is_account_number(overlay(${number} placing d::text from p for 1))
        and substr(${number}, p, 1) <> d::text)::int as wrong,
      count(*) filter (where substr(${number}, p, 1) <> substr(${number}, p + 1, 1)
        and substr(${number}, p, 2) not in ('09', '90')
        and core.is_account_number(overlay(${number} placing substr(${number}, p + 1, 1) || substr(${number}, p, 1) from p for 2)))::int as swapped
    from generate_series(1, 9) as p, generate_series(0, 9) as d`;
  expect({ wrong, swapped }).toEqual({ wrong: 0, swapped: 0 });
});
