import { afterAll, expect, test } from "vitest";
import { newVisitor, sql } from "./project";

const createdUsers: string[] = [];

afterAll(async () => {
  if (createdUsers.length > 0) {
    await sql`delete from auth.users where id in ${sql(createdUsers)} and is_anonymous`;
  }
  await sql.end();
});

async function signIn() {
  const visitor = newVisitor();
  const { data, error } = await visitor.auth.signInAnonymously();
  if (error || !data.user) throw error ?? new Error("no user");
  createdUsers.push(data.user.id);
  return { visitor, id: data.user.id };
}

test("a visitor can sign in anonymously and is recognised", async () => {
  const { visitor, id } = await signIn();
  const { data, error } = await visitor.rpc("whoami");
  expect(error).toBeNull();
  expect(data).toEqual([{ user_id: id, is_anonymous: true }]);
});

test("a deleted user's session belongs to nobody", async () => {
  const { visitor, id } = await signIn();
  await sql`delete from auth.users where id = ${id} and is_anonymous`;
  const { data, error } = await visitor.rpc("whoami");
  expect(error).toBeNull();
  expect(data).toEqual([]);
});

test("nothing can be called without signing in", async () => {
  const { data, error } = await newVisitor().rpc("whoami");
  expect(data).toBeNull();
  expect(error).not.toBeNull();
});

test("the core and public schemas are not exposed", async () => {
  const { visitor } = await signIn();
  for (const schema of ["core", "public"]) {
    // @ts-expect-error These schemas are deliberately missing from the types.
    const { error } = await visitor.schema(schema).from("anything").select();
    expect(error?.code, schema).toBe("PGRST106");
  }
});

test("no function in our schemas is open to everyone or to anon", async () => {
  const open = await sql`
    select p.oid::regprocedure::text as name
    from pg_proc p
    where p.pronamespace in ('api'::regnamespace, 'core'::regnamespace)
      and has_function_privilege('anon', p.oid, 'execute')`;
  expect(open.map((row) => row.name)).toEqual([]);
});

test("new functions are not executable until granted", async () => {
  const rollback = new Error("rollback");
  let allowed: boolean | undefined;
  await sql
    .begin(async (tx) => {
      await tx`create function core.probe() returns int language sql as 'select 1'`;
      const [row] = await tx`
        select has_function_privilege('authenticated', 'core.probe()', 'execute') as allowed`;
      allowed = row.allowed;
      throw rollback;
    })
    .catch((error) => {
      if (error !== rollback) throw error;
    });
  expect(allowed).toBe(false);
});

test("every api function runs with a fixed search path", async () => {
  const loose = await sql`
    select p.oid::regprocedure::text as name
    from pg_proc p
    where p.pronamespace = 'api'::regnamespace
      and not exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%')`;
  expect(loose.map((row) => row.name)).toEqual([]);
});
