import { afterAll, beforeAll, expect, test } from "vitest";
import { balances, brokenChecks, call, connections, createBank, deleteBank, transfer, type Result, type TestBank } from "./bank";
import { sql } from "./project";

const PARALLEL = 8;
const db = connections(PARALLEL);
const banks: TestBank[] = [];

async function bankWith(count: number, balance: number) {
  const bank = await createBank(count, balance);
  banks.push(bank);
  return bank;
}

// Open every connection first, so the requests below really overlap.
beforeAll(async () => {
  await Promise.all(Array.from({ length: PARALLEL }, () => db`select pg_sleep(0.5)`));
});
afterAll(async () => {
  for (const bank of banks) await deleteBank(bank);
  await Promise.all([db.end(), sql.end()]);
});

const codes = (results: Result[]) => results.map((r) => r.code).sort();

test("two transfers that together exceed the balance: only one succeeds", async () => {
  // Rp1.000.000, of which Rp950.000 is available above the minimum balance.
  const bank = await bankWith(3, 1_000_000);
  const [a, b, c] = bank.accounts;
  const results = await Promise.all([
    call(db, bank, transfer("overdraw:1", a.id, b.number, 600_000)),
    call(db, bank, transfer("overdraw:2", a.id, c.number, 600_000)),
  ]);
  expect(codes(results)).toEqual(["insufficient_funds", "ok"]);
  expect((await balances(bank))[0]).toBe(400_000);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("A to B and B to A at the same time, many times: no deadlock", async () => {
  const bank = await bankWith(2, 10_000_000);
  const [a, b] = bank.accounts;
  const loop = (name: string, from: number, to: string) => `
    do $$ declare r jsonb; begin
      perform set_config('app.bank_id', '${bank.id}', false);
      set role bank_api;
      for i in 1 .. 100 loop
        r := core.transfer_internal('swap:${name}:' || i, ${from}, '${to}', 1000, '', 'system');
        assert r ->> 'code' = 'ok', r::text;
        commit;
      end loop;
      reset role;
    end $$`;
  await Promise.all(
    Array.from({ length: PARALLEL }, (_, i) =>
      db.unsafe(i % 2 ? loop(`ab:${i}`, a.id, b.number) : loop(`ba:${i}`, b.id, a.number)),
    ),
  );
  expect(await balances(bank)).toEqual([10_000_000, 10_000_000]);
  const [{ count }] = await sql`select count(*)::int from core.transfers where bank_id = ${bank.id}`;
  expect(count).toBe(PARALLEL * 100);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("the same key sent in parallel creates one journal", async () => {
  const bank = await bankWith(2, 1_000_000);
  const [a, b] = bank.accounts;
  const results = await Promise.all(
    Array.from({ length: PARALLEL * 3 }, () => call(db, bank, transfer("same-key-1", a.id, b.number, 100_000))),
  );
  expect(results[0].code).toBe("ok");
  for (const result of results) expect(result).toEqual(results[0]);
  expect(await balances(bank)).toEqual([900_000, 1_100_000]);
  const [{ count }] = await sql`
    select count(*)::int from core.journals where bank_id = ${bank.id} and kind = 'transfer'`;
  expect(count).toBe(1);
});

test("the daily limit holds when one customer's accounts send at the same time", async () => {
  const bank = await bankWith(2, 90_000_000);
  const [a, b] = bank.accounts;
  const second = await call<number>(db, bank, `core.open_account(${a.customer}, 'savings')`);
  await call(db, bank, `core.post_request('second-account', 'cash_deposit', 'DEP', array[
    ('1020', null, 'debit', 90000000), (null, ${second}, 'credit', 90000000)]::core.entry[], 'staff:1')`);
  // Eight transfers of Rp20 million from two accounts. The limit is Rp100 million.
  const results = await Promise.all(
    Array.from({ length: 8 }, (_, i) =>
      call(db, bank, transfer(`daily:${i}:x`, i % 2 ? a.id : second, b.number, 20_000_000)),
    ),
  );
  expect(codes(results)).toEqual([...Array(3).fill("daily_limit"), ...Array(5).fill("ok")]);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("one journal is reversed only once, however many ask", async () => {
  const bank = await bankWith(2, 1_000_000);
  const [a, b] = bank.accounts;
  const sent = await call(db, bank, transfer("to-reverse", a.id, b.number, 250_000));
  const results = await Promise.all(
    Array.from({ length: PARALLEL }, (_, i) =>
      call(db, bank, `core.reverse_journal('reverse:${i}', ${sent.journalId}, 'test', 'staff:1', 'staff:2')`),
    ),
  );
  expect(codes(results)).toEqual([...Array(PARALLEL - 1).fill("already_reversed"), "ok"]);
  expect(await balances(bank)).toEqual([1_000_000, 1_000_000]);
});

test("thousands of random operations in parallel leave the books right", async () => {
  const bank = await bankWith(12, 5_000_000);
  // Each connection commits after every operation, like separate requests.
  const run = (worker: number) => `
    do $$
    declare
      ids bigint[] := array[${bank.accounts.map((a) => a.id)}];
      numbers text[] := array['${bank.accounts.map((a) => a.number).join("','")}'];
      r jsonb; h record; x int; y int; amount bigint; pick float; done int := 0; refused int := 0;
    begin
      perform setseed(0.0${worker + 1});
      perform set_config('app.bank_id', '${bank.id}', false);
      set role bank_api;
      for i in 1 .. 500 loop
        x := 1 + floor(random() * 12); y := 1 + floor(random() * 12);
        amount := 1 + floor(random() * 900000); pick := random(); r := null;
        if pick < 0.6 then
          r := core.transfer_internal('random:${worker}:' || i, ids[x], numbers[y], amount, '', 'system');
        elsif pick < 0.72 then
          r := core.post_request('random:${worker}:' || i, 'cash_deposit', 'DEP', array[
            ('1020', null, 'debit', amount), (null, ids[x], 'credit', amount)]::core.entry[], 'staff:1');
        elsif pick < 0.84 then
          r := core.post_request('random:${worker}:' || i, 'cash_withdrawal', 'WDR', array[
            (null, ids[x], 'debit', amount), ('1020', null, 'credit', amount)]::core.entry[], 'staff:1');
        elsif pick < 0.9 then
          select * into h from core.place_hold(ids[x], amount, 'test');
          r := jsonb_build_object('code', h.code);
        elsif pick < 0.95 then
          perform core.end_hold(id, 'released') from (
            select id from core.holds where status = 'active' order by random() limit 1) as s;
        elsif pick < 0.98 then
          r := core.reverse_journal('random:${worker}:' || i, (
            select id from core.journals where kind <> 'reversal' order by random() limit 1), 'test', 'staff:1', 'staff:2');
        else
          perform core.set_account_status(ids[x], case when random() < 0.4 then 'frozen' else 'active' end, 'test', 'staff:1');
        end if;
        if r ->> 'code' = 'ok' then done := done + 1; elsif r is not null then refused := refused + 1; end if;
        commit;
      end loop;
      reset role;
      perform set_config('test.done', done::text, false), set_config('test.refused', refused::text, false);
    end $$`;
  const totals = await Promise.all(
    Array.from({ length: PARALLEL }, async (_, i) => {
      const connection = await db.reserve();
      try {
        await connection.unsafe(run(i));
        const [counts] = await connection<{ done: number; refused: number }[]>`
          select current_setting('test.done')::int as done, current_setting('test.refused')::int as refused`;
        return counts;
      } finally {
        connection.release();
      }
    }),
  );
  const done = totals.reduce((sum, t) => sum + t.done, 0);
  const refused = totals.reduce((sum, t) => sum + t.refused, 0);
  console.log(`${done} succeeded, ${refused} were refused`);
  // Both paths must really have been used.
  expect(done).toBeGreaterThan(1_500);
  expect(refused).toBeGreaterThan(100);
  expect(await brokenChecks(bank)).toEqual([]);
  expect(Math.min(...(await balances(bank)))).toBeGreaterThanOrEqual(0);
});
