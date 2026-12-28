import postgres from "postgres";
import { databaseUrl, sql } from "./project";

export type Result = { code: string; journalId?: number; transferId?: number; reference?: string };
export type TestBank = {
  id: string;
  accounts: { id: number; number: string; customer: number }[];
};

/** A small bank with `count` customers who each hold `balance` rupiah. */
export function createBank(count: number, balance: number): Promise<TestBank> {
  return createBankOn(null, Array.from({ length: count }, () => balance));
}

/** The same with a balance for each customer, on a business date of its own. */
export async function createBankOn(date: string | null, balances: number[]): Promise<TestBank> {
  const [row] = await sql.unsafe(`
    do $$
    declare
      v_bank uuid := core.new_bank('test', ${date ? `'${date}'` : "(now() at time zone 'Asia/Jakarta')::date"});
      v_balances constant bigint[] := '{${balances.join(",")}}';
      v_customer bigint;
      v_account bigint;
      v_result jsonb;
    begin
      perform set_config('app.bank_id', v_bank::text, true);
      for i in 1 .. cardinality(v_balances) loop
        insert into core.customers (bank_id, cif, full_name, national_id, birth_date)
        values (v_bank, 'CIF' || i, 'Nasabah ' || i, '00' || lpad(i::text, 14, '0'), '1990-01-01')
        returning id into v_customer;
        set local role bank_api;
        v_account := core.open_account(v_customer, 'savings');
        v_result := core.post_request('setup:deposit:' || i, 'cash_deposit', 'DEP', array[
          ('1010', null, 'debit', v_balances[i]), (null, v_account, 'credit', v_balances[i])]::core.entry[], 'staff:1');
        assert v_result ->> 'code' = 'ok';
        reset role;
      end loop;
      perform set_config('test.bank', v_bank::text, false);
    end $$;
    select current_setting('test.bank') as id`).then((results) => results.at(-1) as unknown as [{ id: string }]);
  const accounts = await sql<TestBank["accounts"]>`
    select id::int, number, customer_id::int as customer from core.accounts where bank_id = ${row.id} order by id`;
  return { id: row.id, accounts: [...accounts] };
}

export async function deleteBank(bank: TestBank | undefined) {
  if (bank) await sql`select core.delete_bank(${bank.id})`;
}

/** Several real connections, so requests truly run at the same time. */
export function connections(count: number) {
  return postgres(databaseUrl, { max: count, connect_timeout: 45, ssl: "require" });
}

/** Runs one expression in its own transaction, with the rights the apps have. */
export async function call<T = Result>(db: postgres.Sql, bank: TestBank, expression: string): Promise<T> {
  const results = await db.unsafe(`
    begin;
    select set_config('app.bank_id', '${bank.id}', true);
    set local role bank_api;
    select to_jsonb(${expression}) as result;
    commit;`).catch(async (error) => {
    // On a single connection the next test would otherwise start in this one's transaction.
    if (db === sql) await sql.unsafe("rollback");
    throw error;
  });
  const row = (results as unknown as { result?: T }[][]).flat().find((r) => r && "result" in r);
  return row!.result as T;
}

export const transfer = (key: string, from: number, toNumber: string, amount: number) =>
  `core.transfer_internal('${key}', ${from}, '${toNumber}', ${amount}, '', 'system')`;

export async function balances(bank: TestBank): Promise<number[]> {
  const rows = await sql`
    select ledger::float8 as ledger from core.account_balances where bank_id = ${bank.id} order by account_id`;
  return rows.map((row) => row.ledger);
}

/** The checks that fail, by name. Empty means the books are right. */
export async function brokenChecks(bank: TestBank, db: postgres.Sql = sql): Promise<string[]> {
  const failed = await call<{ check_key: string }[]>(
    db,
    bank,
    `(select coalesce(jsonb_agg(c), '[]') from core.check_books() as c where not c.ok)`,
  );
  return failed.map((check) => check.check_key);
}
