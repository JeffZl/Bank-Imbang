import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "../../apps/staff/lib/database.types";
import { newVisitor, sql } from "./project";

export type Client = SupabaseClient<Database, "api">;
export type Reply = { code: string; [key: string]: any };
export const roles = ["customer_service", "teller", "supervisor", "fraud_officer", "loan_officer", "finance",
  "operations", "auditor"] as const;
export type Role = (typeof roles)[number];

export const key = () => crypto.randomUUID();
export async function api(client: Client, name: string, args: object = {}): Promise<Reply> {
  const { data, error } = await client.rpc(name as "home", args as never);
  if (error) throw new Error(`${name}: ${error.message}`);
  return data as unknown as Reply;
}

const users: string[] = [];
export async function signIn(): Promise<Client> {
  const client = newVisitor();
  const { data, error } = await client.auth.signInAnonymously();
  if (error || !data.user) throw error ?? new Error("no user");
  users.push(data.user.id);
  return client;
}

/** A new sandbox with a staff website and a phone that is signed in as Budi. */
export async function openSandbox() {
  const staff = await signIn();
  const phone = await signIn();
  await api(staff, "start_sandbox");
  const { demoCode } = await api(staff, "create_demo_code");
  await api(phone, "join_sandbox", { p_demo_code: demoCode });
  const state = await api(staff, "session_state");
  const ids = Object.fromEntries(state.staff.map((s: Reply) => [s.role, s.id])) as Record<Role, number>;
  const [budi, sari] = state.customers as { id: number }[];
  await api(phone, "choose_person", { p_kind: "customer", p_id: budi.id });
  const [account] = (await api(phone, "home")).accounts as { id: number; number: string }[];
  const [{ bank_id }] = await sql`select bank_id from core.sessions where user_id = ${users.at(-1)!}`;
  const [{ number }] = await sql`select number from core.accounts
    where bank_id = ${bank_id} and customer_id = ${sari.id} and product_code not in ('goal', 'deposit') order by id limit 1`;
  return {
    staff, phone, ids, bank: bank_id as string, sari: number as string,
    budi: { id: account.id, number: account.number, customer: budi.id },
    as: (role: Role) => api(staff, "choose_person", { p_kind: "staff", p_id: ids[role] }),
    failingChecks: () => sql.begin(async (tx) => {
      await tx`select set_config('app.bank_id', ${bank_id}, true)`;
      return (await tx`select check_key from core.check_books() where not ok`).map((row) => row.check_key);
    }),
  };
}

/** Deletes every visitor of this file and their banks. */
export async function cleanUp() {
  if (users.length > 0) {
    for (const { bank_id } of await sql`select distinct bank_id from core.sessions where user_id in ${sql(users)}`) {
      await sql`select core.delete_bank(${bank_id})`;
    }
    await sql`delete from auth.users where id in ${sql(users)} and is_anonymous`;
  }
  await sql.end();
}
