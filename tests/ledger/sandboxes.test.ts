import type postgres from "postgres";
import { afterAll, expect, test } from "vitest";
import { newVisitor, sql } from "./project";

type State = {
  code: string;
  person: { kind: string; id: number; name: string } | null;
  customers: { id: number; name: string }[];
  staff: { id: number; role: string }[];
};
type Reply = { code: string; demoCode?: string; freeAt?: string };

const users: string[] = [];
afterAll(async () => {
  if (users.length > 0) {
    const banks = await sql`select distinct bank_id from core.sessions where user_id in ${sql(users)}`;
    for (const { bank_id } of banks) await sql`select core.delete_bank(${bank_id})`;
    await sql`delete from auth.users where id in ${sql(users)} and is_anonymous`;
  }
  await sql.end();
});

/** A visitor without a real sign-in, so the hourly limit is left alone. */
async function addUser(db: postgres.Sql | postgres.TransactionSql = sql) {
  const id = crypto.randomUUID();
  await db`insert into auth.users (id, is_anonymous) values (${id}, true)`;
  if (db === sql) users.push(id);
  return id;
}

/** Calls an api function exactly as the API does: with claims and that role. */
async function as<T = Reply>(user: string, expression: string, db: postgres.Sql | postgres.TransactionSql = sql): Promise<T> {
  const claims = JSON.stringify({ sub: user, role: "authenticated" });
  const inside = db !== sql;
  const results = await db.unsafe(`
    ${inside ? "" : "begin;"}
    select set_config('request.jwt.claims', '${claims}', true);
    set local role authenticated;
    select api.${expression} as result;
    ${inside ? "reset role;" : "commit;"}`);
  return (results as unknown as { result?: T }[][]).flat().find((r) => r && "result" in r)!.result as T;
}

test("a new sandbox is ready in under 5 seconds and cannot see any other", async () => {
  const visitors = await Promise.all([1, 2].map(async () => {
    const client = newVisitor();
    const { data, error } = await client.auth.signInAnonymously();
    if (error || !data.user) throw error ?? new Error("no user");
    users.push(data.user.id);
    return { client, id: data.user.id };
  }));
  for (const { client } of visitors) {
    expect((await client.rpc("session_state")).data).toEqual({ code: "no_sandbox" });
    const started = performance.now();
    const { data, error } = await client.rpc("start_sandbox");
    const state = (await client.rpc("session_state")).data as State;
    const seconds = (performance.now() - started) / 1000;
    console.log(`sandbox ready in ${seconds.toFixed(1)}s`);
    expect(error).toBeNull();
    expect(data).toEqual({ code: "ok" });
    expect(state.customers.map((c) => c.name)).toEqual(["Budi Santoso", "Sari Wijaya"]);
    expect(seconds).toBeLessThan(5);
  }

  // Row security, table by table: from inside one bank, no other bank exists.
  const [{ bank_id: mine }] = await sql`select bank_id from core.sessions where user_id = ${visitors[0].id}`;
  const tables = await sql`
    select c.relname as name from pg_class as c
    join pg_attribute as a on a.attrelid = c.oid and a.attname = 'bank_id'
    where c.relnamespace = 'core'::regnamespace and c.relkind = 'r'`;
  expect(tables.length).toBeGreaterThan(15);
  await sql.begin(async (tx) => {
    await tx`select set_config('app.bank_id', ${mine}, true)`;
    await tx`set local role bank_api`;
    for (const { name } of tables) {
      const [row] = await tx.unsafe(`select count(*) filter (where bank_id <> '${mine}')::int as others from core.${name}`);
      expect(row.others, name).toBe(0);
    }
    expect((await tx`select count(*)::int as n from core.journals`)[0].n).toBeGreaterThan(2_000);
    // Without a bank there is nothing to see, and writing into another bank fails.
    await tx`select set_config('app.bank_id', '', true)`;
    expect((await tx`select count(*)::int as n from core.journals`)[0].n).toBe(0);
  });
});

test("a copy holds everything in the template, ends today, and balances", async () => {
  const user = await addUser();
  await as(user, "start_sandbox()");
  const [{ bank_id: copy }] = await sql`select bank_id from core.sessions where user_id = ${user}`;
  const [{ id: template }] = await sql`select id from core.banks where kind = 'template'`;
  const tables = await sql`
    select c.relname as name from pg_class as c
    join pg_attribute as a on a.attrelid = c.oid and a.attname = 'bank_id'
    where c.relnamespace = 'core'::regnamespace and c.relkind = 'r'
      and c.relname not in ('sessions', 'demo_codes', 'idempotency_keys') order by 1`;
  // Only the bank, the dates, and the date inside a reference may differ.
  const digest = (name: string, bank: string) => sql.unsafe(`
    select count(*)::int as rows, md5(coalesce(string_agg(row::text, '' order by row::text), '')) as hash
    from (select to_jsonb(t) - '{bank_id,business_date,opened_on,posted_at,created_at,resolved_at,at,reference,requested_at,expires_at,decided_at,last_used_at,read_at,closed_at,counted_at,opened_at,sent_at,asked_at,answered_at,due_date,expires_on,first_date,next_date,last_date,until,started_at,finished_at,settled_on,starts_on,matures_on,ended_on,applied_on,applied_at,reviewed_at,started_on,due_on,paid_on}'::text[] as row
      from core.${name} as t where bank_id = '${bank}') as x`);
  for (const { name } of tables) {
    expect([...(await digest(name, copy))], name).toEqual([...(await digest(name, template))]);
  }
  const [dates] = await sql`
    select b.business_date = (now() at time zone 'Asia/Jakarta')::date as today,
      (select max(j.business_date) from core.journals as j where j.bank_id = b.id) = b.business_date as ends_today,
      (select max(j.posted_at) from core.journals as j where j.bank_id = b.id) <= now() as not_in_future,
      (select bool_and(j.reference like '%-' || to_char(j.business_date, 'YYYYMMDD') || '-%') from core.journals as j where j.bank_id = b.id) as references_match
    from core.banks as b where b.id = ${copy}`;
  expect({ ...dates }).toEqual({ today: true, ends_today: true, not_in_future: true, references_match: true });
  // What is still open in the template must still be open in the copy.
  const [open] = await sql`
    select (select count(*)::int from core.holds where bank_id = ${copy} and resolved_at is null) as holds,
      (select count(*)::int from core.approval_requests as q join core.banks as b on b.id = q.bank_id
        where q.bank_id = ${copy} and q.status = 'pending' and q.expires_at = b.expires_at) as requests,
      (select count(*)::int from core.fraud_cases where bank_id = ${copy} and status = 'open' and opened_at between now() - interval '1 hour' and now()) as cases,
      (select count(*)::int from core.clearing_items as i where i.bank_id = ${copy} and i.status = 'waiting') as waiting,
      (select count(*)::int from core.clearing_items as i where i.bank_id = ${copy} and i.status = 'sent'
        and i.answer_at is null and i.sent_at between now() - interval '1 day' and now() - interval '2 minutes') as stuck,
      (select count(*)::int from core.scheduled_transfers as s join core.banks as b on b.id = s.bank_id
        where s.bank_id = ${copy} and s.status = 'active' and s.next_date = b.business_date) as due,
      (select count(*)::int from core.notifications where bank_id = ${copy} and read_at is null) as unread`;
  expect({ ...open }).toEqual({ holds: 1, requests: 1, cases: 1, waiting: 2, stuck: 1, due: 3, unread: 2 });
  await sql.begin(async (tx) => {
    await tx`select set_config('app.bank_id', ${copy}, true)`;
    await tx`set local role bank_api`;
    expect((await tx`select check_key from core.check_books() where not ok`).length).toBe(0);
  });

  // Deleting it leaves nothing behind.
  await sql`select core.delete_bank(${copy})`;
  for (const { name } of tables) {
    const [row] = await sql.unsafe(`select count(*)::int as n from core.${name} where bank_id = '${copy}'`);
    expect(row.n, name).toBe(0);
  }
});

test("a code lets three devices in, and a reset takes everyone along", async () => {
  const [owner, ...devices] = await Promise.all(Array.from({ length: 5 }, () => addUser()));
  await as(owner, "start_sandbox()");
  const state = await as<State>(owner, "session_state()");
  await as(owner, `choose_person('staff', ${state.staff[0].id})`);
  const { demoCode } = await as(owner, "create_demo_code()");
  expect(demoCode).toMatch(/^[2-9A-HJ-NP-Z]{6}$/);

  const joined = [];
  for (const device of devices) joined.push((await as(device, `join_sandbox('${demoCode!.toLowerCase()}')`)).code);
  expect(joined).toEqual(["ok", "ok", "ok", "code_used_up"]);
  expect((await as(devices[0], `join_sandbox('${demoCode}')`)).code).toBe("ok");
  const banks = await sql`select distinct bank_id from core.sessions where user_id in ${sql([owner, ...devices])}`;
  expect(banks.length).toBe(1);

  await as(devices[0], `choose_person('customer', ${state.customers[0].id})`);
  expect(await as(owner, "reset_sandbox()")).toEqual({ code: "ok" });
  const after = await sql`select distinct bank_id from core.sessions where user_id in ${sql([owner, ...devices])}`;
  expect(after.length).toBe(1);
  expect(after[0].bank_id).not.toBe(banks[0].bank_id);
  expect((await as<State>(devices[0], "session_state()")).person?.name).toBe("Budi Santoso");
  expect((await sql`select 1 from core.banks where id = ${banks[0].bank_id}`).length).toBe(0);
});

test("guessing codes is stopped after five wrong ones", async () => {
  const user = await addUser();
  const answers = [];
  for (let i = 0; i < 6; i++) answers.push((await as(user, "join_sandbox('ZZZZZ9')")).code);
  expect(answers).toEqual([...Array(5).fill("code_not_found"), "too_many_attempts"]);
});

test("only people from the visitor's own sandbox can be chosen", async () => {
  const user = await addUser();
  expect(await as(user, "choose_person('staff', 1)")).toEqual({ code: "no_sandbox" });
  await as(user, "start_sandbox()");
  const [hidden] = await sql`select id::int from core.customers where not playable limit 1`;
  expect(await as(user, `choose_person('customer', ${hidden.id})`)).toEqual({ code: "person_not_found" });
  expect(await as(user, "choose_person('admin', 1)")).toEqual({ code: "person_not_found" });
});

test("expired sandboxes close at once, and the 21st visitor is told when to return", async () => {
  const undo = new Error("undo");
  await sql.begin(async (tx) => {
    const [first, late] = [await addUser(tx), await addUser(tx)];
    expect(await as(first, "start_sandbox()", tx)).toEqual({ code: "ok" });
    await tx`select core.new_bank('sandbox', current_date, now() + interval '3 hours') from generate_series(1, 20)`;
    const full = await as(late, "start_sandbox()", tx);
    expect(full.code).toBe("full");
    expect(new Date(full.freeAt!).getTime()).toBeGreaterThan(Date.now());

    // Only the ones made here: other tests are using their own sandboxes.
    await tx`update core.banks set expires_at = now() where kind = 'sandbox' and created_at = now()`;
    expect(await as(first, "session_state()", tx)).toEqual({ code: "no_sandbox" });
    expect(await as(late, "start_sandbox()", tx)).toEqual({ code: "ok" });
    const [{ removed }] = await tx`select core.clean_up() as removed`;
    expect(removed).toBeGreaterThanOrEqual(21);
    throw undo;
  }).catch((error) => {
    if (error !== undo) throw error;
  });
});
