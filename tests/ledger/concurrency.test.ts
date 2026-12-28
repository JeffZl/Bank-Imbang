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
    ('1010', null, 'debit', 90000000), (null, ${second}, 'credit', 90000000)]::core.entry[], 'staff:1')`);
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
  // Everyone gets a card, bills, a goal, and a weekly transfer that is due now.
  await call(db, bank, "(select 1 from core.add_companies())");
  for (const [i, a] of bank.accounts.entries()) {
    await call(db, bank, `(select 1 from core.add_extras(${a.customer}, ${a.id}))`);
    await call(db, bank, `core.create_goal('random-goal:${i}', ${a.customer}, 'Tujuan', 1000000)`);
    await call(db, bank, `core.create_schedule('random-schedule:${i}', ${a.customer}, ${a.id}, 'internal', null,
      '${bank.accounts[(i + 5) % 12].number}', ${1_000 + i}, '', 'weekly', (select business_date from core.banks where id = '${bank.id}'))`);
  }
  // Each connection commits after every operation, like separate requests.
  const run = (worker: number) => `
    do $$
    declare
      ids bigint[] := array[${bank.accounts.map((a) => a.id)}];
      customers bigint[] := array[${bank.accounts.map((a) => a.customer)}];
      numbers text[] := array['${bank.accounts.map((a) => a.number).join("','")}'];
      r jsonb; h record; x int; y int; amount bigint; pick float; done int := 0; refused int := 0;
    begin
      perform setseed(0.0${worker + 1});
      perform set_config('app.bank_id', '${bank.id}', false);
      set role bank_api;
      for i in 1 .. 500 loop
        x := 1 + floor(random() * 12); y := 1 + floor(random() * 12);
        amount := 1 + floor(random() * 900000); pick := random(); r := null;
        if pick < 0.12 then
          r := core.send_transfer('random:${worker}:' || i, ids[x], case when random() < 0.6 then 'instant' else 'clearing' end,
            'sungai', '7100000012', amount, '', 'system');
        elsif pick < 0.2 then
          -- In account order, like the simulator, though each answer is its own step.
          select transfer_id into y from core.clearing_items where status = 'sent' order by random() limit 1;
          if y is not null then perform core.answer_transfer(y, random() < 0.6); end if;
        elsif pick < 0.21 then
          perform core.send_batch('staff:1');
        elsif pick < 0.25 then
          r := core.receive_transfer('random:${worker}:' || i, numbers[y], amount, 'sungai', '7100000012', '', 'system');
        elsif pick < 0.28 then
          r := core.card_purchase('random:${worker}:' || i, customers[x], (array['kopi', 'toko', 'elektronik'])[1 + y % 3]);
        elsif pick < 0.31 then
          r := core.top_up('random:${worker}:' || i, customers[x], ids[x], 25000);
        elsif pick < 0.33 then
          r := core.pay_bill('random:${worker}:' || i, customers[x], (select id from core.bills where customer_id = customers[x] order by random() limit 1), ids[x]);
        elsif pick < 0.4 then
          r := core.move_goal('random:${worker}:' || i, customers[x], (select id from core.goals where customer_id = customers[x]), ids[x],
            case when random() < 0.6 then 'in' else 'out' end, amount);
        elsif pick < 0.41 then
          perform core.run_schedules('staff:1');
        elsif pick < 0.65 then
          r := core.transfer_internal('random:${worker}:' || i, ids[x], numbers[y], amount, '', 'system');
        elsif pick < 0.72 then
          r := core.post_request('random:${worker}:' || i, 'cash_deposit', 'DEP', array[
            ('1010', null, 'debit', amount), (null, ids[x], 'credit', amount)]::core.entry[], 'staff:1');
        elsif pick < 0.84 then
          r := core.post_request('random:${worker}:' || i, 'cash_withdrawal', 'WDR', array[
            (null, ids[x], 'debit', amount), ('1010', null, 'credit', amount)]::core.entry[], 'staff:1');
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
  const [items] = await sql`select count(*) filter (where status = 'accepted')::int as accepted,
    count(*) filter (where status = 'rejected')::int as rejected, count(*) filter (where status in ('waiting', 'sent'))::int as open
    from core.clearing_items where bank_id = ${bank.id}`;
  console.log(`other banks: ${items.accepted} accepted, ${items.rejected} rejected, ${items.open} still in clearing`);
  expect(Math.min(items.accepted, items.rejected, items.open)).toBeGreaterThan(0);
  const [kinds] = await sql`select count(*) filter (where kind = 'bill_payment')::int as bills, count(*) filter (where kind = 'card_purchase')::int as purchases,
    count(*) filter (where kind = 'goal_in')::int as saved, count(*) filter (where kind = 'goal_out')::int as taken from core.journals where bank_id = ${bank.id}`;
  console.log("everyday payments:", { ...kinds });
  expect(Math.min(...Object.values(kinds))).toBeGreaterThan(0);
  // One payment per bill and per scheduled date, however often it was tried.
  const [twice] = await sql`select (select count(*) - count(distinct request_key) from core.transfers where bank_id = ${bank.id})::int as keys,
    (select count(*) from core.transfers where bank_id = ${bank.id} and request_key like 'schedule:%')::int as scheduled`;
  expect(twice.keys).toBe(0);
  expect(twice.scheduled).toBeLessThanOrEqual(12);
  expect(await brokenChecks(bank)).toEqual([]);
  expect(Math.min(...(await balances(bank)))).toBeGreaterThanOrEqual(0);
});

test("tellers and supervisors working at the same time leave every drawer right", async () => {
  const bank = await bankWith(6, 40_000_000);
  const people = await sql<{ id: number; role: string }[]>`
    insert into core.staff (bank_id, full_name, role)
    select ${bank.id}, 'Pegawai ' || r, r from unnest(array['teller', 'teller', 'teller', 'supervisor', 'supervisor']) as r
    returning id::int, role`;
  const tellers = people.filter((p) => p.role === "teller").map((p) => p.id);
  const supervisors = people.filter((p) => p.role === "supervisor").map((p) => p.id);
  const run = (worker: number) => `
    do $$
    declare
      ids bigint[] := array[${bank.accounts.map((a) => a.id)}];
      me bigint := ${worker < 6 ? tellers[worker % 3] : supervisors[worker % 2]};
      r jsonb; pick float; k text; cash bigint; done int := 0;
    begin
      perform setseed(0.1${worker});
      perform set_config('app.bank_id', '${bank.id}', false);
      set role bank_api;
      for i in 1 .. 300 loop
        perform pg_sleep(${worker >= 6 ? 0.03 : 0.02});
        pick := random(); k := 'counter:${worker}:' || i; r := null;
        if ${worker >= 6} then
          r := core.decide_request((select id from core.approval_requests where status = 'pending' order by random() limit 1),
            pick < 0.8, 'uji', me);
        elsif pick < 0.8 then
          r := core.counter_cash(k, case when random() < 0.5 then 'cash_deposit' else 'cash_withdrawal' end,
            ids[1 + floor(random() * 6)], (1 + floor(random() ^ 2 * 300))::bigint * 100000, me);
        elsif pick < 0.92 then
          r := core.request_vault_transfer(k, (array['open', 'open', 'top_up', 'return'])[1 + floor(random() * 4)::int], 50000000, me);
        else
          select core.drawer_cash(id) into cash from core.cash_drawers where staff_id = me and status = 'open';
          r := core.close_drawer(k, jsonb_build_object('100000', greatest(coalesce(cash, 0) / 100000 - floor(random() * 2)::int, 0)), me);
        end if;
        if r ->> 'code' in ('ok', 'held') then done := done + 1; end if;
        commit;
      end loop;
      reset role;
      perform set_config('test.done', done::text, false);
    end $$`;
  const totals = await Promise.all(
    Array.from({ length: PARALLEL }, async (_, i) => {
      const connection = await db.reserve();
      try {
        await connection.unsafe(run(i));
        return (await connection<{ done: number }[]>`select current_setting('test.done')::int as done`)[0].done;
      } finally {
        connection.release();
      }
    }),
  );
  const [seen] = await sql`
    select count(*) filter (where status = 'closed')::int as closed,
      (select array_agg(distinct status) from core.approval_requests where bank_id = ${bank.id}) as outcomes
    from core.cash_drawers where bank_id = ${bank.id}`;
  console.log(`${totals.reduce((a, b) => a + b, 0)} steps at the counter, ${seen.closed} drawers closed`);
  expect(seen.closed).toBeGreaterThan(3);
  // What else happens, such as one left waiting, depends on who was faster.
  expect(seen.outcomes).toEqual(expect.arrayContaining(["approved", "rejected"]));
  expect(await brokenChecks(bank)).toEqual([]);
});

test("two visitors reach for the last place: one gets it, and one visitor never gets two", async () => {
  // Alone in this run, so no other test finds the bank full. The fillers end by
  // themselves if this test is stopped halfway.
  const users: string[] = [crypto.randomUUID(), crypto.randomUUID()];
  const fillers = await sql`
    select core.new_bank('sandbox', current_date, now() + interval '5 minutes') as id
    from generate_series(1, 19 - (select count(*)::int from core.banks where kind = 'sandbox' and expires_at > now()))`;
  const start = (user: string) => db.begin(async (tx) => {
    await tx`select set_config('request.jwt.claims', ${JSON.stringify({ sub: user, role: "authenticated" })}, true)`;
    await tx`set local role authenticated`;
    return (await tx`select api.start_sandbox() as reply`)[0].reply.code as string;
  });
  try {
    await sql`insert into auth.users (id, is_anonymous) select unnest(${users}::uuid[]), true`;
    const codes = await Promise.all(users.map(start));
    expect([...codes].sort()).toEqual(["full", "ok"]);
    const lucky = users[codes.indexOf("ok")];
    // Two taps, once there is room again.
    const other = users.find((user) => user !== lucky)!;
    await sql`select core.delete_bank(${fillers[0].id}), core.delete_bank(${fillers[1].id})`;
    fillers.splice(0, 2);
    const before = await sql`select count(*)::int as n from core.banks where kind = 'sandbox'`;
    expect(await Promise.all([start(other), start(other)])).toEqual(["ok", "ok"]);
    const after = await sql`select count(*)::int as n from core.banks where kind = 'sandbox'`;
    expect(after[0].n).toBe(before[0].n + 1);
  } finally {
    for (const { id } of fillers) await sql`select core.delete_bank(${id})`;
    for (const { bank_id } of await sql`select bank_id from core.sessions where user_id in ${sql(users)}`) {
      await sql`select core.delete_bank(${bank_id})`;
    }
    await sql`delete from auth.users where id in ${sql(users)} and is_anonymous`;
  }
});
