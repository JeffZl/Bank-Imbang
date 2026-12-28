import { afterAll, beforeAll, expect, test } from "vitest";
import { sql } from "./project";
import { api, cleanUp, key, openSandbox, type Reply } from "./visitors";

// Payments as the apps make them, in a real sandbox where the timer gives the
// other banks' answers.
let sandbox: Awaited<ReturnType<typeof openSandbox>>;
let demo: Record<string, Reply>;
beforeAll(async () => {
  sandbox = await openSandbox();
  const options = await api(sandbox.phone, "transfer_options");
  demo = Object.fromEntries(options.demoRecipients.map((r: Reply) => [r.outcome, r]));
});
afterAll(cleanUp);

const send = (to: Reply, amount: number, kind = "instant", k = key()) => api(sandbox.phone, "request_transfer", {
  p_key: k, p_from: sandbox.budi.id, p_to_number: to.number, p_amount: amount, p_note: "", p_pin: "123456", p_kind: kind, p_bank: to.bank });
const slip = (id: string) => api(sandbox.phone, "slip", { p_id: id }).then((r) => r.slip ?? r);
const ledger = async () => (await api(sandbox.phone, "home")).accounts[0].ledger as number;
async function until(id: string, wanted: string) {
  const started = performance.now();
  for (;;) {
    const now = await slip(id);
    if (now.status === wanted) return Math.round(performance.now() - started);
    if (performance.now() - started > 25_000) throw new Error(`${id} is still ${now.status}, not ${wanted}`);
    await new Promise((r) => setTimeout(r, 400));
  }
}

test("the other bank answers by itself, and the phone hears it live", async () => {
  const { channel } = await api(sandbox.phone, "session_state");
  await sandbox.phone.realtime.setAuth();
  const heard: Reply[] = [];
  await new Promise<void>((resolve, reject) => {
    sandbox.phone.channel(channel, { config: { private: true } })
      .on("broadcast", { event: "transfer" }, ({ payload }) => heard.push(payload as Reply))
      .subscribe((s) => (s === "SUBSCRIBED" ? resolve() : s !== "CLOSED" ? reject(new Error(s)) : undefined));
  });
  const before = await ledger();
  const [good, bad] = [await send(demo.accept, 1_000_000), await send(demo.reject, 500_000)];
  expect(good).toMatchObject({ code: "ok", slip: { status: "processing", clearing: "sent", fee: 2_500, total: 1_002_500,
    to: { name: demo.accept.name, bank: "Bank Sungai" } } });
  const waits = await Promise.all([until(good.slip.id, "completed"), until(bad.slip.id, "returned")]);
  console.log(`answered after ${waits.join(" and ")}ms`);
  // Only the accepted one is gone, with its fee.
  expect(await ledger()).toBe(before - 1_002_500);
  expect(heard.map((h) => `${h.transferId}:${h.status}`)).toEqual(expect.arrayContaining([
    `${good.transferId}:completed`, `${bad.transferId}:returned`]));
  await sandbox.phone.removeAllChannels();
  const { items } = await api(sandbox.phone, "activity");
  expect(items.filter((i: Reply) => i.slip === bad.slip.id).map((i: Reply) => [i.kind, i.direction, i.amount]).sort()).toEqual(
    [["transfer_out", "out", 502_500], ["transfer_return", "in", 502_500]]);
});

test("a repeated or settled request pays the other bank once", async () => {
  const before = await ledger();
  const k = key();
  const answers = await Promise.all([1, 2, 3].map(() => send(demo.accept, 20_000, "clearing", k)));
  expect(new Set(answers.map((a) => a.transferId)).size).toBe(1);
  expect((await api(sandbox.phone, "settle_transfer", { p_key: k })).transferId).toBe(answers[0].transferId);
  expect(await ledger()).toBe(before - 22_900);
  // Settled before it arrived: it can never be sent.
  const late = key();
  expect((await api(sandbox.phone, "settle_transfer", { p_key: late })).code).toBe("not_sent");
  expect((await send(demo.accept, 20_000, "instant", late)).code).toBe("not_sent");
  expect(await ledger()).toBe(before - 22_900);
});

test("operations sees what is stuck, asks, and the answer settles it", async () => {
  const { as, staff, bank } = sandbox;
  const sent = await send(demo.silent, 300_000);
  await sql`update core.clearing_items set sent_at = now() - interval '3 minutes' where bank_id = ${bank} and transfer_id = ${sent.transferId}`;
  await as("finance");
  const seen = await api(staff, "clearing");
  expect(seen).toMatchObject({ code: "ok", canAct: false });
  expect(seen.balance).toBe(seen.explained);
  expect(seen.balance).toBeGreaterThan(0);
  expect((await api(staff, "ask_bank", { p_transfer: sent.transferId })).code).toBe("not_allowed");

  await as("operations");
  const home = await api(staff, "staff_home");
  expect(home.stuck.map((i: Reply) => i.id)).toContain(sent.transferId);
  // Kliring from the template and from the test before.
  expect(home.waitingForBatch).toBe(3);
  expect((await api(staff, "ask_bank", { p_transfer: sent.transferId })).code).toBe("ok");
  // The template's own stuck transfer turns out to be refused.
  const old = home.stuck.find((i: Reply) => i.id !== sent.transferId);
  expect((await api(staff, "ask_bank", { p_transfer: old.id })).code).toBe("ok");
  expect(await api(staff, "send_batch")).toMatchObject({ code: "ok", items: 3 });
  await until(sent.slip.id, "completed");
  for (let i = 0; i < 40; i++) {
    if ((await api(staff, "clearing")).open.length === 0) break;
    await new Promise((r) => setTimeout(r, 500));
  }
  const after = await api(staff, "clearing");
  expect(after).toMatchObject({ balance: 0, explained: 0, open: [] });
  expect(after.closed.find((i: Reply) => i.id === old.id).status).toBe("rejected");
  expect(after.batches[0]).toMatchObject({ items: 3 });
  expect(await sandbox.failingChecks()).toEqual([]);
});

test("money from another bank arrives with the sender's name", async () => {
  const { as, staff } = sandbox;
  await as("operations");
  const before = await ledger();
  expect((await api(staff, "simulate_incoming", { p_key: key(), p_number: sandbox.budi.number, p_amount: 750_000 })).code).toBe("ok");
  expect(await ledger()).toBe(before + 750_000);
  const [item] = (await api(sandbox.phone, "activity")).items;
  expect(item).toMatchObject({ kind: "transfer_in", direction: "in", amount: 750_000, party: expect.any(String) });
  expect(await slip(item.slip)).toMatchObject({ direction: "in", from: { bank: "Bank Sungai", name: item.party }, to: { bank: null } });
});

test("staff can follow a transfer from its first journal to its last", async () => {
  const { as, staff } = sandbox;
  const { items } = await api(sandbox.phone, "activity");
  const back = items.find((i: Reply) => i.kind === "transfer_return");
  await as("finance");
  const first = await api(staff, "journal", { p_id: back.slip });
  expect(first).toMatchObject({ kind: "transfer_out", reversal: "not_reversible", clearing: { status: "rejected", sent: null } });
  const last = await api(staff, "journal", { p_id: String(first.clearing.closed.id) });
  expect(last).toMatchObject({ kind: "transfer_return", clearing: { closed: null, sent: { id: first.id } } });
  expect(last.party).toBe(first.party);
});

test("the approval shows the other bank and the fee", async () => {
  const { as, staff } = sandbox;
  await send(demo.accept, 25_000_000);
  await as("supervisor");
  const [request] = (await api(staff, "approvals", { p_waiting: true })).items;
  expect(request).toMatchObject({ kind: "transfer", transferKind: "instant", fee: 2_500, amount: 25_000_000,
    to: { name: demo.accept.name, bank: "Bank Sungai", number: demo.accept.number } });
  expect((await api(sandbox.phone, "transfer_options")).recipients).toContainEqual(
    expect.objectContaining({ bank: "sungai", number: demo.accept.number, name: demo.accept.name }));
});

test("a QR code names its owner and is no use to other apps", async () => {
  const { phone, budi, sari } = sandbox;
  const mine = await api(phone, "my_qr", { p_account: budi.id, p_amount: 45_000 });
  expect(mine).toMatchObject({ code: "ok", text: `IMBANG:${budi.number}:45000`, number: budi.number });
  expect(await api(phone, "read_qr", { p_text: `imbang:${sari}:45000 ` })).toMatchObject({ code: "ok", name: "Sari Wijaya", number: sari, amount: 45_000 });
  expect(await api(phone, "read_qr", { p_text: `IMBANG:${sari}` })).toMatchObject({ code: "ok", amount: null });
  for (const [text, code] of [["00020101021126570011ID.DANA.WWW", "invalid_qr"], [`IMBANG:${sari}:0`, "invalid_qr"], ["IMBANG:1234567890", "invalid_number"], ["", "invalid_qr"]]) {
    expect((await api(phone, "read_qr", { p_text: text })).code, text).toBe(code);
  }
});

test("a lost answer never pays a bill, a goal, or a purchase twice", async () => {
  const { phone, budi } = sandbox;
  const { unpaid } = await api(phone, "bills");
  const { goals } = await api(phone, "goals");
  const calls: [string, object, number][] = [
    ["pay_bill", { p_bill: unpaid[0].id, p_from: budi.id, p_pin: "123456" }, unpaid[0].total],
    ["top_up", { p_from: budi.id, p_amount: 25_000, p_pin: "123456" }, 25_000],
    ["move_goal", { p_goal: goals[0].id, p_account: budi.id, p_action: "in", p_amount: 10_000, p_pin: "123456" }, 10_000],
    ["try_purchase", { p_shop: "kopi" }, 38_000],
  ];
  for (const [name, args, cost] of calls) {
    const before = await ledger();
    const k = key();
    const [first, second] = [await api(phone, name, { p_key: k, ...args }), await api(phone, name, { p_key: k, ...args })];
    expect(first, name).toMatchObject({ code: "ok", slip: { status: "completed", total: cost } });
    expect(second.journalId, name).toBe(first.journalId);
    expect((await api(phone, "settle_transfer", { p_key: k })).slip, name).toEqual(first.slip);
    expect(await ledger(), name).toBe(before - cost);
    // Settled before it arrived: it can never be paid.
    const late = key();
    expect((await api(phone, "settle_transfer", { p_key: late })).code).toBe("not_sent");
    expect((await api(phone, name, { p_key: late, ...args })).code, name).toBe("not_sent");
  }
  // One line per movement: a goal is not shown as money in and money out.
  const { items } = await api(phone, "activity");
  expect(items.slice(0, 4).map((i: Reply) => [i.kind, i.direction, i.party])).toEqual([["card_purchase", "out", "Kopi Contoh"],
    ["goal_in", "out", goals[0].name], ["bill_payment", "out", "Seluler Contoh"], ["bill_payment", "out", unpaid[0].company]]);
});

test("customer service blocks a card, and the customer sees it but cannot undo it", async () => {
  const { as, staff, phone, budi } = sandbox;
  await as("customer_service");
  const block = (p_blocked: boolean, p_reason = "Hilang") => api(staff, "block_customer_card", { p_customer: budi.customer, p_blocked, p_reason });
  expect((await block(true, " ")).code).toBe("reason_required");
  expect((await block(true)).code).toBe("ok");
  expect((await api(phone, "card")).card).toMatchObject({ status: "blocked", blockedBy: "staff" });
  expect((await api(phone, "try_purchase", { p_key: key(), p_shop: "kopi" })).code).toBe("card_blocked");
  expect((await api(phone, "unblock_card", { p_pin: "123456" })).code).toBe("blocked_by_bank");
  const seen = await api(staff, "customer", { p_id: budi.customer });
  // Staff see the last four digits, never the whole number.
  expect(seen.card).toMatchObject({ status: "blocked", number: expect.stringMatching(/^\d{4}$/) });
  expect(seen.history[0]).toMatchObject({ action: "card.blocked", by: { role: "customer_service" } });
  expect((await block(false)).code).toBe("ok");
  expect((await api(phone, "read_notifications")).items.slice(0, 2).map((n: Reply) => n.kind)).toEqual(["card_unblocked", "card_blocked"]);
  expect((await api(phone, "unblock_card", { p_pin: "000000" })).code).toBe("wrong_pin");
});

test("limits need the PIN, and the app hears what is left", async () => {
  const { phone, budi, sari } = sandbox;
  const used = (await api(phone, "daily_limit")).used;
  expect((await api(phone, "set_daily_limit", { p_limit: used + 500_000, p_pin: "999999" })).code).toBe("wrong_pin");
  expect((await api(phone, "set_daily_limit", { p_limit: used + 500_000, p_pin: "123456" })).code).toBe("ok");
  expect(await api(phone, "daily_limit")).toMatchObject({ limit: used + 500_000, used, left: 500_000 });
  expect((await api(phone, "transfer_options")).dailyLeft).toBe(500_000);
  expect(await api(phone, "review_transfer", { p_from: budi.id, p_to_number: sari, p_amount: 500_001 })).toMatchObject({ code: "own_limit", remaining: 500_000 });
  expect((await api(phone, "set_daily_limit", { p_limit: null, p_pin: "123456" })).code).toBe("ok");
  expect((await api(phone, "set_card_limits", { p_each: 2_000_000, p_daily: 1_000_000, p_pin: "123456" })).code).toBe("invalid_limit");
  expect((await api(phone, "set_card_limits", { p_each: 1_000_000, p_daily: 2_000_000, p_pin: "123456" })).code).toBe("ok");
  expect((await api(phone, "try_purchase", { p_key: key(), p_shop: "elektronik" }))).toMatchObject({ code: "card_limit_each", maximum: 1_000_000 });
});

test("a scheduled transfer is sent when operations runs the day", async () => {
  const { as, staff, phone, budi, sari } = sandbox;
  const { today } = await api(phone, "transfer_options");
  const plan = { p_from: budi.id, p_to_number: sari, p_amount: 123_000, p_kind: "internal", p_bank: null, p_repeat: "monthly", p_date: today };
  expect(await api(phone, "review_schedule", plan)).toMatchObject({ code: "ok", name: "Sari Wijaya", fee: 0, total: 123_000, dates: { length: 3 } });
  const k = key();
  const [one, two] = await Promise.all([1, 2].map(() => api(phone, "create_schedule", { p_key: k, p_note: "Kos", p_pin: "123456", ...plan })));
  expect(two).toEqual(one);
  const before = await ledger();
  await as("operations");
  const { due } = await api(staff, "scheduled_payments");
  // The template's three and this one.
  expect(due).toHaveLength(4);
  expect((await api(staff, "staff_home")).schedulesDue).toBe(4);
  expect(await api(staff, "run_schedules")).toMatchObject({ code: "ok", done: 3, failed: 1, left: 0 });
  expect(await api(staff, "run_schedules")).toMatchObject({ code: "ok", done: 0, failed: 0 });
  // Budi's own from the template and the new one.
  expect(await ledger()).toBe(before - 223_000);
  const mine = (await api(phone, "schedules")).items.find((s: Reply) => s.id === one.scheduleId);
  expect(mine).toMatchObject({ status: "active", lastCode: "ok", lastDate: today });
  expect((await api(phone, "cancel_schedule", { p_id: mine.id })).code).toBe("ok");
  expect((await api(phone, "schedules")).items.find((s: Reply) => s.id === mine.id).status).toBe("cancelled");
  expect(await sandbox.failingChecks()).toEqual([]);
});
