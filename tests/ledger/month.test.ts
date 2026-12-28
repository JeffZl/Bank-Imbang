import { afterAll, beforeAll, expect, test } from "vitest";
import { sql } from "./project";
import { api, cleanUp, key, openSandbox, type Reply } from "./visitors";

// Closing days the way the Operations page does it, in a visitor's own bank.
let sandbox: Awaited<ReturnType<typeof openSandbox>>;
beforeAll(async () => {
  sandbox = await openSandbox();
});
afterAll(cleanUp);

const send = (amount: number) => api(sandbox.phone, "request_transfer", {
  p_key: key(), p_from: sandbox.budi.id, p_to_number: sandbox.sari, p_amount: amount, p_note: "", p_pin: "123456" });
const home = () => api(sandbox.phone, "home");
async function finish() {
  let reply: Reply = { code: "ok", status: "closing" };
  let calls = 0;
  for (; reply.status === "closing" && calls < 80; calls++) {
    reply = await api(sandbox.staff, "continue_closing");
    expect(reply.run.status, JSON.stringify(reply.run.steps)).not.toBe("failed");
  }
  return { reply, calls };
}

test("a day closes only after the drawers, and takes waiting requests with it", async () => {
  const { staff, as } = sandbox;
  await as("operations");
  const before = await api(staff, "day_closing");
  expect(before).toMatchObject({ status: "open", canAct: true, tellers: ["Bayu Adiputra"], waiting: 1, run: null, months: [] });
  expect(await api(staff, "close_day", { p_to_month_end: false })).toEqual({ code: "drawers_open", tellers: ["Bayu Adiputra"] });

  await as("teller");
  let { cash } = (await api(staff, "cash")).drawer;
  const notes: Record<string, number> = {};
  for (const note of [100_000, 5_000, 1_000, 100]) {
    notes[note] = Math.floor(cash / note);
    cash %= note;
  }
  expect((await api(staff, "close_drawer", { p_key: key(), p_notes: notes })).code).toBe("ok");

  const { available } = await home();
  const held = await send(25_000_000);
  expect(held.code).toBe("held");
  expect((await home()).available).toBe(available - 25_000_000);

  await as("operations");
  expect(await api(staff, "close_day", { p_to_month_end: false })).toMatchObject({ code: "ok", status: "closing", run: { date: before.date, steps: {} } });
  const early = await send(1_000);
  expect(early.code).toBe("day_closing");
  await as("supervisor");
  const [waiting] = (await api(staff, "approvals", { p_waiting: true })).items;
  expect((await api(staff, "decide_request", { p_id: waiting.id, p_approve: true })).code).toBe("day_closing");

  await as("operations");
  const { reply } = await finish();
  expect(reply.status).toBe("open");
  expect(Date.parse(reply.date) - Date.parse(before.date)).toBe(86_400_000);
  // The template's waiting transfer and the one above, its two batch items, and its three due schedules.
  expect(reply.run.steps).toMatchObject({
    requests: { result: { expired: 2 } }, clearing: { result: { items: 2, amount: 3_750_000 } },
    payments: { result: { done: 2, failed: 1 } }, books: { result: { checks: 10 } } });
  expect((await api(sandbox.phone, "slip", { p_id: held.slip.id })).slip.status).toBe("expired");
  // Budi's weekly Rp100.000 went out, and the hold came back.
  const after = await home();
  expect(after.available).toBeGreaterThanOrEqual(available - 100_000 - 10_000);
  expect(after.accounts[0].held).toBe(0);
  expect((await send(1_000)).code).toBe("ok");
});

test("one action closes the rest of the month, and the customer sees interest and tax", async () => {
  const { staff, phone, bank, as } = sandbox;
  await as("operations");
  const { monthEnd } = await api(staff, "day_closing");
  expect((await api(staff, "close_day", { p_to_month_end: true })).run.until).toBe(monthEnd);
  const began = performance.now();
  const { reply, calls } = await finish();
  console.log(`closed up to ${monthEnd} in ${((performance.now() - began) / 1000).toFixed(1)}s, ${calls} calls`);
  expect(reply.date > monthEnd).toBe(true);
  expect(reply.months[0]).toMatchObject({ date: monthEnd, interest: expect.any(Number), tax: expect.any(Number) });

  const { items } = await api(phone, "activity", {});
  const of = (kind: string) => items.find((i: Reply) => i.kind === kind && i.day === monthEnd);
  const [interest, tax, fee] = [of("interest"), of("interest_tax"), of("account_fee")];
  expect(interest).toMatchObject({ direction: "in" });
  expect(tax).toMatchObject({ direction: "out", amount: Math.floor(interest.amount / 5), slip: interest.slip });
  expect(fee).toMatchObject({ direction: "out", amount: 10_000 });
  expect((await api(phone, "slip", { p_id: interest.slip })).slip).toMatchObject({
    kind: "interest", direction: "in", amount: interest.amount, tax: tax.amount, total: interest.amount - tax.amount, date: monthEnd, from: null });
  expect((await api(phone, "read_notifications")).items.some((n: Reply) => n.kind === "interest_paid")).toBe(true);

  await as("auditor");
  const { items: log } = await api(staff, "audit_log", { p_kind: "day" });
  expect(log[0]).toMatchObject({ action: "day.closed", target: { kind: "day", label: monthEnd }, by: { role: "operations" } });
  const checks = (await api(staff, "check_books")).checks as Reply[];
  expect(checks.filter((c) => !c.ok)).toEqual([]);
  const [{ days }] = await sql`select count(*)::int as days from core.eod_steps where bank_id = ${bank} and step = 'next_day'`;
  expect(days).toBeGreaterThan(0);
});

test("the month that just ended has its statement, and its place in the reports", async () => {
  const { staff, phone, budi, sari, as } = sandbox;
  const { months } = await api(phone, "statement_months", { p_account: budi.id });
  const month = await api(phone, "statement", { p_account: budi.id, p_month: months[0] });
  const { accounts } = await api(phone, "home");
  expect(month).toMatchObject({ code: "ok", name: "Budi Santoso", number: budi.number, month: months[0] });
  expect(month.closing).toBe(accounts.find((a: Reply) => a.id === budi.id).ledger);
  // The same words and amounts as the activity shows.
  const { items } = await api(phone, "activity", {});
  const last = month.entries.at(-1);
  expect(items.find((i: Reply) => i.id === `l${last.id}`)).toMatchObject({ kind: last.kind, amount: last.amount, day: last.date });

  // Not the month that still runs, and not the account of somebody else.
  const now = new Date(`${months[0]}T00:00:00Z`);
  now.setUTCMonth(now.getUTCMonth() + 1);
  expect(await api(phone, "statement", { p_account: budi.id, p_month: now.toISOString().slice(0, 10) })).toEqual({ code: "statement_not_ready" });
  const [other] = await sql`select id::int from core.accounts where bank_id = ${sandbox.bank} and number = ${sari}`;
  expect(await api(phone, "statement", { p_account: other.id, p_month: months[0] })).toEqual({ code: "account_not_found" });
  expect(await api(phone, "statement_months", { p_account: other.id })).toEqual({ code: "account_not_found" });

  await as("finance");
  const reports = await api(staff, "financial_reports");
  expect(reports).toMatchObject({ code: "ok", date: month.to, lastDate: month.to });
  expect(reports.balance.assets).toBe(reports.balance.liabilitiesAndEquity);
});

test("customer service wakes an account that was dormant", async () => {
  const { staff, budi, bank, as } = sandbox;
  await as("customer_service");
  expect((await api(staff, "wake_account", { p_account: budi.id })).code).toBe("not_dormant");
  await sql`update core.accounts set status = 'dormant' where bank_id = ${bank} and id = ${budi.id}`;
  expect((await send(1_000)).code).toBe("account_not_active");
  expect((await api(staff, "wake_account", { p_account: budi.id })).code).toBe("ok");
  expect((await send(1_000)).code).toBe("ok");
});
