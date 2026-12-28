import { afterAll, beforeAll, expect, test } from "vitest";
import { sql } from "./project";
import { api, cleanUp, key, openSandbox, roles, signIn, type Role } from "./visitors";

let sandbox: Awaited<ReturnType<typeof openSandbox>>;
beforeAll(async () => {
  sandbox = await openSandbox();
});
afterAll(cleanUp);

const customers: Role[] = ["customer_service", "teller", "supervisor", "fraud_officer", "loan_officer", "auditor"];
const all: Role[] = [...roles];

// Who may use each function. The arguments are refused later, so an allowed
// role changes nothing.
const staffOnly: [string, object, Role[]][] = [
  ["staff_home", {}, all],
  ["search_customers", {}, customers],
  ["customer", { p_id: 0 }, customers],
  ["customer_activity", { p_id: 0 }, customers],
  ["register_customer", { p_seed: 1, p_product: "none" }, ["customer_service"]],
  ["open_account", { p_key: key(), p_customer: 0, p_product: "savings" }, ["customer_service"]],
  ["reset_pin", { p_customer: 0 }, ["customer_service"]],
  ["request_closing", { p_key: key(), p_account: 0, p_reason: "x" }, ["customer_service"]],
  ["cash", {}, ["teller", "supervisor", "auditor"]],
  ["find_account", { p_number: "1" }, ["teller"]],
  ["review_counter", { p_kind: "cash_deposit", p_number: "1", p_to_number: null, p_amount: 0 }, ["teller"]],
  ["counter", { p_key: key(), p_kind: "cash_deposit", p_number: "1", p_to_number: null, p_amount: 0 }, ["teller"]],
  ["request_vault_transfer", { p_key: key(), p_direction: "return", p_amount: 0 }, ["teller"]],
  ["review_count", { p_notes: { "3": 1 } }, ["teller"]],
  ["close_drawer", { p_key: key(), p_notes: { "3": 1 } }, ["teller"]],
  ["approvals", { p_waiting: true }, ["customer_service", "teller", "supervisor", "fraud_officer", "loan_officer", "finance", "auditor"]],
  ["settle_request", { p_key: key() }, ["customer_service", "teller", "fraud_officer", "finance"]],
  ["decide_request", { p_id: 0, p_approve: true }, ["supervisor"]],
  ["fraud_cases", { p_open: true }, ["supervisor", "fraud_officer", "auditor"]],
  ["decide_case", { p_id: 0, p_action: "clear", p_note: "x" }, ["fraud_officer"]],
  ["freeze_account", { p_account: 0, p_note: "x" }, ["fraud_officer"]],
  ["request_unfreeze", { p_key: key(), p_account: 0, p_reason: "x" }, ["fraud_officer"]],
  ["trial_balance", {}, ["finance", "auditor"]],
  ["financial_reports", {}, ["finance", "auditor"]],
  ["loan_book", {}, ["supervisor", "loan_officer", "auditor"]],
  ["loan_application", { p_id: 0 }, ["supervisor", "loan_officer", "auditor"]],
  ["loan", { p_id: 0 }, ["supervisor", "loan_officer", "auditor"]],
  ["review_application", { p_id: 0, p_send: true, p_note: "" }, ["loan_officer"]],
  ["request_write_off", { p_loan: 0, p_reason: "" }, ["loan_officer"]],
  ["journals", {}, ["finance", "auditor"]],
  ["ledger_entries", { p_account: "1010" }, ["finance", "auditor"]],
  // Everyone who can see a customer, and everyone on the proof page.
  ["journal", { p_id: "0" }, all],
  ["request_reversal", { p_key: key(), p_journal: 0, p_reason: "x" }, ["finance"]],
  ["clearing", {}, ["supervisor", "finance", "operations", "auditor"]],
  ["send_batch", {}, ["operations"]],
  ["ask_bank", { p_transfer: 0 }, ["operations"]],
  ["simulate_incoming", { p_key: key(), p_number: "1", p_amount: 0 }, ["operations"]],
  ["scheduled_payments", {}, ["operations", "auditor"]],
  ["run_schedules", {}, ["operations"]],
  ["day_closing", {}, ["operations", "auditor"]],
  ["continue_closing", {}, ["operations"]],
  ["wake_account", { p_account: 0 }, ["customer_service"]],
  ["block_customer_card", { p_customer: 0, p_blocked: true, p_reason: "x" }, ["customer_service"]],
  ["audit_log", {}, ["auditor"]],
  ["check_books", {}, all],
  ["proof", {}, all],
  ["proof_transfer", { p_run: 0, p_number: 1 }, all],
  ["finish_proof", { p_run: 0 }, all],
];
// "start_proof" with an unknown kind answers "not_allowed" to everyone, so it is
// tried for real in its own test.
const customersOnly: [string, object][] = [
  ["home", {}],
  ["activity", {}],
  ["slip", { p_id: "t0" }],
  ["transfer_options", {}],
  ["find_recipient", { p_number: "1" }],
  ["remove_recipient", { p_id: 0 }],
  ["review_transfer", { p_from: 0, p_to_number: "1", p_amount: 0 }],
  ["request_transfer", { p_key: key(), p_from: 0, p_to_number: "1", p_amount: 0, p_note: "", p_pin: "" }],
  ["settle_transfer", { p_key: key() }],
  ["check_pin", { p_pin: "123456" }],
  ["change_pin", { p_old: "123456", p_new: "x" }],
  ["enable_quick_unlock", { p_pin: "123456" }],
  ["disable_quick_unlock", {}],
  ["quick_unlock", { p_key: "x" }],
  ["spending", {}],
  ["devices", {}],
  ["remove_device", { p_id: 0 }],
  ["read_notifications", {}],
  ["my_qr", { p_account: 0 }],
  ["read_qr", { p_text: "x" }],
  ["bills", {}],
  ["pay_bill", { p_key: key(), p_bill: 0, p_from: 0, p_pin: "123456" }],
  ["top_up", { p_key: key(), p_from: 0, p_amount: 0, p_pin: "123456" }],
  ["card", {}],
  ["block_card", {}],
  ["unblock_card", { p_pin: "123456" }],
  ["set_card_limits", { p_each: 0, p_daily: 0, p_pin: "123456" }],
  ["try_purchase", { p_key: key(), p_shop: "none" }],
  ["goals", {}],
  ["create_goal", { p_key: key(), p_name: "", p_target: 0 }],
  ["move_goal", { p_key: key(), p_goal: 0, p_account: 0, p_action: "in", p_amount: 0, p_pin: "123456" }],
  ["deposits", {}],
  ["review_deposit", { p_from: 0, p_amount: 0, p_months: 1 }],
  ["open_deposit", { p_key: key(), p_from: 0, p_amount: 0, p_months: 0, p_at_maturity: "payout", p_pin: "123456" }],
  ["withdraw_deposit", { p_key: key(), p_deposit: 0, p_total: 0, p_pin: "123456" }],
  // A valid choice for a deposit that does not exist: an unknown choice is answered like a refused role.
  ["set_deposit_end", { p_deposit: 0, p_at_maturity: "payout" }],
  ["statement_months", { p_account: 0 }],
  ["statement", { p_account: 0, p_month: "2026-01-01" }],
  ["loans", {}],
  ["simulate_loan", { p_amount: 0, p_months: 0 }],
  ["review_loan", { p_account: 0, p_amount: 0, p_months: 0, p_income: 0, p_debts: 0 }],
  // A valid purpose: an unknown one is answered like a refused role.
  ["apply_for_loan", { p_key: key(), p_account: 0, p_amount: 0, p_months: 0, p_purpose: "home", p_income: 0, p_debts: 0, p_pin: "123456" }],
  ["cancel_application", { p_id: 0 }],
  ["pay_loan", { p_key: key(), p_loan: 0, p_from: 0, p_all: false, p_total: 0, p_pin: "123456" }],
  ["schedules", {}],
  ["review_schedule", { p_from: 0, p_to_number: "1", p_amount: 0, p_kind: "internal", p_bank: null, p_repeat: "once", p_date: "2026-01-01" }],
  ["create_schedule", { p_key: key(), p_from: 0, p_to_number: "1", p_amount: 0, p_note: "", p_kind: "internal", p_bank: null,
    p_repeat: "once", p_date: "2026-01-01", p_pin: "123456" }],
  ["cancel_schedule", { p_id: 0 }],
  ["daily_limit", {}],
  ["set_daily_limit", { p_limit: 0, p_pin: "123456" }],
];
const elsewhere = [
  // For everyone who signed in, before they are anybody. See the sandbox tests.
  "whoami", "session_state", "start_sandbox", "reset_sandbox", "join_sandbox", "create_demo_code",
  "choose_person", "new_identity", "open_own_account", "my_channel",
  // Below.
  "start_proof", "simulate_new_device", "close_day",
];
const refused = (code: string) => ["not_allowed", "no_person", "no_sandbox"].includes(code);

test("every function the apps can call is on one of these lists", async () => {
  const rows = await sql`select distinct proname as name from pg_proc where pronamespace = 'api'::regnamespace`;
  const known = [...staffOnly.map(([name]) => name), ...customersOnly.map(([name]) => name), ...elsewhere];
  expect(rows.map((row) => row.name).sort()).toEqual(known.sort());
});

test("each role can use exactly its own functions", async () => {
  const { staff, as } = sandbox;
  const everything = [...staffOnly, ...customersOnly.map(([name, args]) => [name, args, []] as [string, object, Role[]])];
  for (const role of roles) {
    await as(role);
    const answers = await Promise.all(everything.map(([name, args]) => api(staff, name, args)));
    const allowed = everything.filter((_, i) => !refused(answers[i].code)).map(([name]) => name);
    expect(allowed, role).toEqual(everything.filter(([, , who]) => who.includes(role)).map(([name]) => name));
    expect(refused((await api(staff, "simulate_new_device")).code), role).toBe(true);
    // The template's drawer is open, so nobody really closes the day here.
    expect((await api(staff, "close_day", { p_to_month_end: false })).code, role).toBe(role === "operations" ? "drawers_open" : "not_allowed");
  }
});

test("a customer can use nothing meant for staff", async () => {
  const { phone } = sandbox;
  const answers = await Promise.all(staffOnly.map(([name, args]) => api(phone, name, args)));
  expect(answers.map((a) => a.code)).toEqual(staffOnly.map(() => "not_allowed"));
  expect((await api(phone, "start_proof", { p_kind: "tap" })).code).toBe("not_allowed");
  expect((await api(phone, "close_day", { p_to_month_end: false })).code).toBe("not_allowed");
  const own = await Promise.all(customersOnly.map(([name, args]) => api(phone, name, args)));
  expect(own.map((a) => refused(a.code))).toEqual(customersOnly.map(() => false));
});

test("someone who is nobody yet can use none of it", async () => {
  const { staff } = sandbox;
  const stranger = await signIn();
  const { demoCode } = await api(staff, "create_demo_code");
  const calls = [...staffOnly.map(([name, args]) => [name, args] as const), ...customersOnly,
    ["start_proof", { p_kind: "tap" }] as const, ["simulate_new_device", {}] as const, ["close_day", { p_to_month_end: false }] as const];
  for (const code of ["no_sandbox", "no_person"]) {
    const answers = await Promise.all(calls.map(([name, args]) => api(stranger, name, args)));
    expect(calls.map(([name], i) => [name, answers[i].code])).toEqual(calls.map(([name]) => [name, code]));
    await api(stranger, "join_sandbox", { p_demo_code: demoCode });
  }
});
