import { afterAll, beforeAll, expect, test } from "vitest";
import { sql } from "./project";
import { api, cleanUp, key, openSandbox, type Reply } from "./visitors";

// The fraud, audit, and proof pages, and the security screens of the phone.
let sandbox: Awaited<ReturnType<typeof openSandbox>>;
beforeAll(async () => {
  sandbox = await openSandbox();
});
afterAll(cleanUp);

const send = (amount: number, pin = "123456") => api(sandbox.phone, "request_transfer", {
  p_key: key(), p_from: sandbox.budi.id, p_to_number: sandbox.sari, p_amount: amount, p_note: "", p_pin: pin });
const cases = async (open = true) => (await api(sandbox.staff, "fraud_cases", { p_open: open })).items as Reply[];
const newest = async () => (await api(sandbox.staff, "approvals", { p_waiting: true })).items[0];

test("the template brings one open alert with the transfers that caused it", async () => {
  await sandbox.as("fraud_officer");
  const [only, ...others] = await cases();
  expect(others).toEqual([]);
  expect(only).toMatchObject({ customer: { name: "Eko Nurcahyo" }, held: 0,
    alerts: [{ rule: "near_limit", transfers: [{ amount: 24_000_000 }, { amount: 23_000_000 }, { amount: 22_000_000 }] }] });
  expect(Date.now() - Date.parse(only.openedAt)).toBeLessThan(3_600_000);
});

test("joining with a code is not a new device, but a simulated one holds a large transfer", async () => {
  const { phone, staff, budi, as } = sandbox;
  const { items } = await api(phone, "devices");
  expect(items).toMatchObject([{ current: true, isNew: false }]);
  expect((await send(10_000_000)).code).toBe("ok");
  await api(phone, "simulate_new_device");
  expect((await api(phone, "devices")).items[0].isNew).toBe(true);
  const held = await send(11_000_000);
  expect(held).toMatchObject({ code: "held", slip: { status: "held" } });
  expect(JSON.stringify(held)).not.toContain("device");

  await as("fraud_officer");
  const mine = (await cases()).find((c) => c.customer.id === budi.customer)!;
  expect(mine).toMatchObject({ held: 11_000_000, alerts: [{ rule: "new_device" }] });
  expect(await api(staff, "decide_case", { p_id: mine.id, p_action: "clear", p_note: "Perangkat milik nasabah" }))
    .toEqual({ code: "ok", status: "cleared" });
  expect((await api(phone, "slip", { p_id: held.slip.id })).slip.status).toBe("completed");
  // What the officer accepted once is not held again.
  expect((await send(10_000_000)).code).toBe("ok");
});

test("a new PIN replaces the old one and is watched, and staff can reset it", async () => {
  const { phone, staff, budi, as } = sandbox;
  const change = (old: string, to: string) => api(phone, "change_pin", { p_old: old, p_new: to });
  expect((await change("123456", "12345")).code).toBe("invalid_pin");
  expect((await change("123456", "123456")).code).toBe("same_pin");
  expect(await change("000000", "654321")).toMatchObject({ code: "wrong_pin", attemptsLeft: 2 });
  expect((await change("123456", "654321")).code).toBe("ok");
  expect((await api(phone, "session_state")).person.demoPin).toBe(false);
  expect((await send(1_000)).code).toBe("wrong_pin");
  expect((await send(10_000_000, "654321")).code).toBe("held");
  await as("customer_service");
  expect((await api(staff, "reset_pin", { p_customer: budi.customer })).code).toBe("ok");
  expect((await send(1_000)).code).toBe("ok");
  expect((await api(phone, "session_state")).person.demoPin).toBe(true);
});

test("tellers and customer service see that an account is frozen, but not why", async () => {
  const { staff, budi, as } = sandbox;
  await as("fraud_officer");
  const freeze = (note: string) => api(staff, "freeze_account", { p_account: budi.id, p_note: note });
  expect((await freeze(" ")).code).toBe("reason_required");
  expect((await freeze("Rahasia petugas")).code).toBe("ok");
  expect((await freeze("Rahasia petugas")).code).toBe("ok");
  for (const role of ["teller", "customer_service", "loan_officer"] as const) {
    await as(role);
    const page = await api(staff, "customer", { p_id: budi.customer });
    expect(page.accounts[0].status).toBe("frozen");
    expect(page.openCase, role).toBeNull();
    expect(JSON.stringify(page), role).not.toContain("Rahasia petugas");
  }
  expect(JSON.stringify([await api(sandbox.phone, "home"), await api(sandbox.phone, "read_notifications")])).not.toContain("Rahasia");
  await as("fraud_officer");
  expect((await api(staff, "request_unfreeze", { p_key: key(), p_account: budi.id, p_reason: "Sudah jelas" })).code).toBe("held");
  await as("supervisor");
  expect(await newest()).toMatchObject({ kind: "unfreeze", amount: 0, account: { number: budi.number } });
  expect((await api(staff, "decide_request", { p_id: (await newest()).id, p_approve: true })).status).toBe("approved");
});

test("closing an account moves the rest, minimum included, after a supervisor agrees", async () => {
  const { staff, phone, budi, as } = sandbox;
  await as("customer_service");
  const close = (account: number, reason = "Permintaan nasabah") =>
    api(staff, "request_closing", { p_key: key(), p_account: account, p_reason: reason });
  // The account that pays a loan stays until the loan is paid.
  expect((await close(budi.id)).code).toBe("pays_loan");
  const [loan] = (await api(phone, "loans")).loans;
  expect((await api(phone, "pay_loan", { p_key: key(), p_loan: loan.id, p_from: budi.id, p_all: true, p_total: loan.payoff.total, p_pin: "123456" })).code).toBe("ok");
  expect((await close(budi.id)).code).toBe("last_account");
  await api(staff, "open_account", { p_key: key(), p_customer: budi.customer, p_product: "savings" });
  const [, second] = (await api(phone, "home")).accounts;
  await api(phone, "request_transfer", { p_key: key(), p_from: budi.id, p_to_number: second.number, p_amount: 300_000, p_note: "", p_pin: "123456" });
  const before = (await api(phone, "home")).accounts[0].ledger;
  expect((await close(second.id, "")).code).toBe("reason_required");
  expect((await close(second.id)).code).toBe("held");
  expect((await close(second.id)).code).toBe("already_requested");
  await as("supervisor");
  const request = await newest();
  expect(request).toMatchObject({ kind: "close_account", amount: 300_000, to: { number: budi.number } });
  const decided = await api(staff, "decide_request", { p_id: request.id, p_approve: true });
  expect(decided.status).toBe("approved");
  const { accounts } = await api(phone, "home");
  expect(accounts).toMatchObject([{ id: budi.id, ledger: before + 300_000 }]);
  expect((await api(phone, "slip", { p_id: `j${decided.journalId}` })).slip).toMatchObject({ kind: "account_close", amount: 300_000 });
});

test("five taps make one journal, and the books are checked with real numbers", async () => {
  const { staff, as } = sandbox;
  await as("finance");
  const { run } = await api(staff, "start_proof", { p_kind: "tap" });
  const taps = await Promise.all(Array.from({ length: 5 }, () => api(staff, "proof_transfer", { p_run: run, p_number: 1 })));
  expect(new Set(taps.map((t) => JSON.stringify(t))).size).toBe(1);
  const { result } = await api(staff, "finish_proof", { p_run: run });
  expect(result).toMatchObject({ succeeded: 1, journals: 1, totalBefore: result.totalAfter });
  expect((await api(staff, "journal", { p_id: String(result.journalId) })).total).toBe(1_000);
  expect((await api(staff, "proof_transfer", { p_run: run, p_number: 2 })).code).toBe("not_found");
  const { checks } = await api(staff, "check_books");
  expect(checks).toHaveLength(10);
  expect(checks.every((c: Reply) => c.ok && c.left === c.right && c.problems === 0)).toBe(true);
});

test("a stress test cannot send one number twice, and waits its turn", async () => {
  const { staff, as } = sandbox;
  await as("operations");
  const started = await api(staff, "start_proof", { p_kind: "load" });
  if (started.code === "proof_busy") return; // Someone else is running one right now.
  expect((await api(staff, "start_proof", { p_kind: "load" })).code).toBe("proof_busy");
  const numbers = [...Array(40).keys(), ...Array(40).keys()].map((n) => n + 1);
  const answers = await Promise.all(numbers.map((n) => api(staff, "proof_transfer", { p_run: started.run, p_number: n })));
  expect(answers.slice(40)).toEqual(answers.slice(0, 40));
  const finish = () => api(staff, "finish_proof", { p_run: started.run });
  const [first, second] = await Promise.all([finish(), finish()]);
  expect(second).toEqual(first);
  expect(first.result.journals).toBe(first.result.succeeded);
  expect(first.result.succeeded + first.result.refused).toBe(40);
  expect(first.result.totalAfter).toBe(first.result.totalBefore);
  expect((await api(staff, "start_proof", { p_kind: "load" })).code).toBe("proof_wait");
  // The test accounts stay out of the way.
  await as("customer_service");
  expect(JSON.stringify((await api(staff, "search_customers", { p_after: 0 })).items)).not.toContain("Akun Uji");
});

test("the audit log shows who did what, and who looked at whom", async () => {
  const { staff, as, ids, budi } = sandbox;
  await as("auditor");
  const everything: Reply[] = [];
  for (let before: number | null = null; ; ) {
    const { items, next } = (await api(staff, "audit_log", { p_date: null, p_before: before })) as Reply;
    everything.push(...items);
    if (!next || everything.length > 200) break;
    before = next;
  }
  const times = everything.map((e) => Date.parse(e.at));
  expect(times).toEqual([...times].sort((a, b) => b - a));
  expect(new Set(everything.map((e) => e.id)).size).toBe(everything.length);
  const actions = new Set(everything.map((e) => e.action));
  for (const action of ["alert.raised", "case.cleared", "account.status", "request.created", "request.approved",
    "pin.changed", "pin.reset", "device.added", "proof.started", "proof.finished", "account.opened", "customer.viewed"]) {
    expect(actions, action).toContain(action);
  }
  const views = (await api(staff, "audit_log", { p_kind: "view", p_staff: ids.teller })).items;
  expect(views).toMatchObject([{ action: "customer.viewed", by: { role: "teller" }, target: { label: "Budi Santoso", customerId: budi.customer } }]);
  expect(JSON.stringify(everything)).not.toMatch(/654321|123456/);
  const changed = everything.find((e) => e.action === "account.status" && e.after.status === "frozen")!;
  expect(changed).toMatchObject({ before: { status: "active" }, after: { reason: "Rahasia petugas" } });
});

test("the books are right after all of it", async () => {
  expect(await sandbox.failingChecks()).toEqual([]);
});
