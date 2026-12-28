import { afterAll, beforeAll, expect, test } from "vitest";
import { brokenChecks, call, connections, createBank, deleteBank, type Result, type TestBank } from "./bank";
import { sql } from "./project";

// Transfers to other banks, straight in the database, where a test gives the
// other bank's answers itself. The timer only works in sandboxes.
const db = connections(4);
let bank: TestBank;
let staff: Record<string, number>;
let next = 0;

beforeAll(async () => {
  bank = await createBank(40, 300_000_000);
  await sql`insert into core.staff (bank_id, full_name, role) values (${bank.id}, 'Petugas', 'fraud_officer'),
    (${bank.id}, 'Penyelia', 'supervisor'), (${bank.id}, 'Operasional', 'operations')`;
  staff = Object.fromEntries((await sql`select role, id::int as id from core.staff where bank_id = ${bank.id}`).map((s) => [s.role, s.id]));
});
afterAll(async () => {
  await deleteBank(bank);
  await Promise.all([db.end(), sql.end()]);
});

type Account = TestBank["accounts"][number];
type Reply = Result & { requestId?: number; minimum?: number; maximum?: number; items?: number; total?: number; opensAt?: string };
const OK = ["sungai", "7100000012"] as const;
const OTHER = ["karang", "7212345677"] as const;
const person = () => bank.accounts[next++];
const run = <T = Reply>(expression: string) => call<T>(db, bank, expression);
/** A time yesterday in Jakarta, so the bank's own opening deposits come later. */
const at = (time: string) =>
  `(((now() at time zone 'Asia/Jakarta')::date - 1) + time '${time}') at time zone 'Asia/Jakarta'`;
const send = (from: Account, amount: number, kind = "instant", to: readonly [string, string] = OK, time = "12:00", actor = `customer:${from.customer}`) =>
  run(`core.send_transfer('${crypto.randomUUID()}', ${from.id}, '${kind}', '${to[0]}', '${to[1]}', ${amount}, '', '${actor}', ${at(time)})`);
const answer = (id: number, accepted: boolean) => run<string>(`core.answer_transfer(${id}, ${accepted})`);
const money = async (who: Account) =>
  (await sql`select ledger::float8 as ledger, held::float8 as held from core.account_balances where bank_id = ${bank.id} and account_id = ${who.id}`)[0];
const transfer = async (id: number) =>
  (await sql`select t.status, t.reason, i.status as clearing from core.transfers as t
    left join core.clearing_items as i on i.bank_id = t.bank_id and i.transfer_id = t.id where t.bank_id = ${bank.id} and t.id = ${id}`)[0];
const gl = async (code: string) =>
  (await sql`select coalesce(sum(case side when 'credit' then amount else -amount end), 0)::float8 as n
    from core.journal_lines where bank_id = ${bank.id} and gl_code = ${code}`)[0].n as number;
const START = 300_000_000;

test("an accepted transfer leaves through clearing and ends at the central bank", async () => {
  const a = person();
  const [clearing, central, fees] = [await gl("2310"), await gl("1110"), await gl("4010")];
  const sent = await send(a, 1_000_000);
  expect(sent.code).toBe("ok");
  expect(await money(a)).toEqual({ ledger: START - 1_002_500, held: 0 });
  expect(await gl("2310")).toBe(clearing + 1_000_000);
  expect(await transfer(sent.transferId!)).toMatchObject({ status: "processing", clearing: "sent" });
  expect(await brokenChecks(bank)).toEqual([]);

  expect(await answer(sent.transferId!, true)).toBe("ok");
  expect(await transfer(sent.transferId!)).toMatchObject({ status: "completed", clearing: "accepted" });
  expect([await gl("2310"), await gl("1110"), await gl("4010")]).toEqual([clearing, central + 1_000_000, fees + 2_500]);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("a rejected transfer returns the amount and its fee exactly, also to a frozen account", async () => {
  for (const [kind, amount] of [["instant", 1], ["clearing", 7_654_321], ["high_value", 100_000_000]] as const) {
    const a = person();
    const [fees, central] = [await gl("4010"), await gl("1110")];
    let id = (await send(a, amount, kind, OK, "12:00", "system")).transferId!;
    if (kind === "clearing") await run(`core.send_batch('staff:${staff.operations}')`);
    if (kind === "high_value") {
      // Always above the approval limit. The supervisor's check is at this moment,
      // so opening hours must not depend on when the test runs.
      const [q] = await sql`select id::int as id from core.approval_requests where bank_id = ${bank.id} and transfer_id = ${id}`;
      expect(await money(a)).toEqual({ ledger: START, held: amount + 25_000 });
      expect((await run(`core.decide_request(${q.id}, true, null, ${staff.supervisor}, ${at("12:05")})`)).code).toBe("ok");
    }
    expect((await money(a)).held).toBe(0);
    expect((await money(a)).ledger).toBeLessThan(START - amount);
    await run(`core.freeze_account(${a.id}, 'uji', 'staff:${staff.fraud_officer}')`);
    expect(await answer(id, false), kind).toBe("ok");
    expect(await money(a), kind).toEqual({ ledger: START, held: 0 });
    expect(await transfer(id)).toEqual({ status: "returned", reason: "refused_by_bank", clearing: "rejected" });
    expect([await gl("4010"), await gl("1110")]).toEqual([fees, central]);
  }
  expect(await brokenChecks(bank)).toEqual([]);
});

test("the same answer twice, or two different ones at once, counts once", async () => {
  const a = person();
  const { transferId: first } = await send(a, 50_000);
  expect(await answer(first!, false)).toBe("ok");
  expect(await answer(first!, false)).toBe("not_waiting");
  expect(await answer(first!, true)).toBe("not_waiting");
  expect((await money(a)).ledger).toBe(START);

  for (let round = 0; round < 4; round++) {
    const { transferId } = await send(a, 10_000, "instant", OK, "12:00", "system");
    const answers = await Promise.all([true, false, true, false].map((yes) => answer(transferId!, yes)));
    expect([...answers].sort()).toEqual(["not_waiting", "not_waiting", "not_waiting", "ok"]);
    const won = [true, false, true, false][answers.indexOf("ok")];
    expect((await transfer(transferId!)).status).toBe(won ? "completed" : "returned");
  }
  expect(await brokenChecks(bank)).toEqual([]);
});

test("without an answer nothing moves, and asking is only possible once it is stuck", async () => {
  const a = person();
  const { transferId: id } = await send(a, 2_000_000, "instant", ["rimba", "7300000044"]);
  await sql`update core.clearing_items set sent_at = now() where bank_id = ${bank.id} and transfer_id = ${id!}`;
  const [item] = await sql`select answer_at from core.clearing_items where bank_id = ${bank.id} and transfer_id = ${id!}`;
  expect(item.answer_at).toBeNull();
  const ask = () => run(`core.ask_bank(${id}, 'staff:${staff.operations}')`);
  expect(await ask()).toEqual({ code: "not_stuck" });
  await sql`update core.clearing_items set sent_at = now() - interval '2 minutes 1 second' where bank_id = ${bank.id} and transfer_id = ${id!}`;
  const before = await money(a);
  expect(await ask()).toEqual({ code: "ok" });
  expect(await ask()).toEqual({ code: "ok" });
  // Asking moves no money. Only the answer does.
  expect(await money(a)).toEqual(before);
  expect(await transfer(id!)).toMatchObject({ status: "processing", clearing: "sent" });
  expect(await sql`select count(*)::int as n from core.audit_logs where bank_id = ${bank.id} and action = 'transfer.asked'`).toMatchObject([{ n: 1 }]);
  expect(await answer(id!, true)).toBe("ok");
  expect(await ask()).toEqual({ code: "already_answered" });
  expect(await run("core.ask_bank(0, 'x')")).toEqual({ code: "not_found" });
});

test("each kind keeps its own limits and hours", async () => {
  const a = person();
  const check = (kind: string, amount: number | null, time = "12:00", to: readonly [string, string] = OK) =>
    run<Reply & { fee?: number; review?: boolean }>(`core.check_sending(${a.id}, '${kind}', '${to[0]}', '${to[1]}', ${amount}, null, ${at(time)})`);
  expect(await check("instant", 24_999_999)).toMatchObject({ code: "ok", fee: 2_500, review: false });
  expect(await check("instant", 25_000_000)).toMatchObject({ code: "ok", review: true });
  expect(await check("instant", 250_000_000)).toMatchObject({ code: "ok" });
  expect(await check("instant", 250_000_001)).toEqual({ code: "amount_too_large", maximum: 250_000_000 });
  expect(await check("clearing", 1_000_000_000)).toMatchObject({ code: "ok", fee: 2_900 });
  expect(await check("clearing", 1_000_000_001)).toEqual({ code: "amount_too_large", maximum: 1_000_000_000 });
  expect(await check("high_value", 99_999_999)).toEqual({ code: "amount_too_small", minimum: 100_000_000 });
  expect(await check("high_value", 100_000_000)).toMatchObject({ code: "ok", fee: 25_000, review: true });
  for (const [time, open] of [["07:59:59", false], ["08:00", true], ["15:59:59", true], ["16:00", false]] as const) {
    expect((await check("high_value", 100_000_000, time)).code, time).toBe(open ? "ok" : "outside_hours");
    expect((await check("instant", 5_000, time)).code, time).toBe("ok");
  }
  expect((await check("instant", 0)).code).toBe("invalid_amount");
  expect((await check("instant", null)).code).toBe("invalid_amount");
  for (const kind of ["cash", "incoming", "x"]) expect((await check(kind, 5_000)).code, kind).toBe("invalid_kind");
  // A number belongs to one bank, and a typing mistake is caught.
  expect((await check("instant", 5_000, "12:00", ["rimba", OK[1]])).code).toBe("recipient_not_found");
  expect((await check("instant", 5_000, "12:00", ["sungai", "7100000013"])).code).toBe("recipient_not_found");
  expect((await check("instant", 5_000, "12:00", ["sungai", bank.accounts[1].number])).code).toBe("recipient_not_found");
});

test("the fee must fit too, and a refusal moves nothing", async () => {
  const a = person();
  const most = START - 50_000 - 2_900;
  expect((await send(a, most + 1, "clearing", OK, "12:00", "system")).code).toBe("insufficient_funds");
  expect(await money(a)).toEqual({ ledger: START, held: 0 });
  expect((await send(a, most, "clearing", OK, "12:00", "system")).code).toBe("held");
  expect(await money(a)).toEqual({ ledger: START, held: most + 2_900 });
});

test("a supervisor's decision sends it or returns amount and fee", async () => {
  const [a, b] = [person(), person()];
  const request = async (id: number) =>
    (await sql`select id::int as id from core.approval_requests where bank_id = ${bank.id} and transfer_id = ${id}`)[0].id;
  const yes = await send(a, 25_000_000);
  expect(yes.code).toBe("held");
  expect((await money(a)).held).toBe(25_002_500);
  const both = await Promise.all([1, 2].map(async () => run(`core.decide_request(${await request(yes.transferId!)}, true, null, ${staff.supervisor})`)));
  expect(both.map((r) => r.code)).toEqual(["ok", "ok"]);
  expect(await money(a)).toEqual({ ledger: START - 25_002_500, held: 0 });
  expect(await transfer(yes.transferId!)).toMatchObject({ status: "processing", clearing: "sent" });

  const no = await send(b, 30_000_000);
  await run(`core.decide_request(${await request(no.transferId!)}, false, 'Tidak jelas', ${staff.supervisor})`);
  expect(await money(b)).toEqual({ ledger: START, held: 0 });
  expect(await transfer(no.transferId!)).toMatchObject({ status: "rejected", clearing: null });
});

test("Kliring waits for a batch, and two presses send it once", async () => {
  const a = person();
  await run(`core.send_batch('staff:${staff.operations}')`);
  const ids = [];
  for (const amount of [100_000, 200_000, 300_000]) ids.push((await send(a, amount, "clearing")).transferId!);
  expect((await transfer(ids[0])).clearing).toBe("waiting");
  expect(await answer(ids[0], true)).toBe("not_waiting");
  expect(await run(`core.ask_bank(${ids[0]}, 'x')`)).toEqual({ code: "not_stuck" });
  const presses = await Promise.all([1, 2, 3].map(() => run(`core.send_batch('staff:${staff.operations}')`)));
  expect(presses.map((p) => p.code).sort()).toEqual(["nothing_waiting", "nothing_waiting", "ok"]);
  expect(presses.find((p) => p.code === "ok")).toMatchObject({ items: 3, total: 600_000 });
  for (const id of ids) expect(await answer(id, id !== ids[1])).toBe("ok");
  expect((await money(a)).ledger).toBe(START - 100_000 - 300_000 - 2 * 2_900);
  expect(await brokenChecks(bank)).toEqual([]);
});

test("an account cannot be closed, nor finance reverse it, while money is on its way", async () => {
  const a = person();
  const [{ id: second }] = await sql.begin(async (tx) => {
    await tx`select set_config('app.bank_id', ${bank.id}, true)`;
    return tx`select core.open_account(${a.customer}, 'savings')::int as id`;
  });
  const sent = await send(a, 500_000);
  const close = () => run<string | null>(`core.check_closing(${a.id}, ${second})`);
  expect(await close()).toBe("money_in_clearing");
  expect(await run<string>(`core.check_reversal(${sent.journalId})`)).toBe("not_reversible");
  await answer(sent.transferId!, false);
  expect(await close()).toBeNull();
  const [{ journal_id }] = await sql`select journal_id::int from core.clearing_items where bank_id = ${bank.id} and transfer_id = ${sent.transferId!}`;
  expect(await run<string>(`core.check_reversal(${journal_id})`)).toBe("not_reversible");
});

test("money from another bank arrives once, and is refused before anything is posted", async () => {
  const a = person();
  const receive = (key: string, number: string, amount: number, from = "7100000012") =>
    run(`core.receive_transfer('${key}', '${number}', ${amount}, 'sungai', '${from}', '', 'system')`);
  const key = crypto.randomUUID();
  const [first, second] = [await receive(key, a.number, 750_000), await receive(key, a.number, 750_000)];
  expect(first.code).toBe("ok");
  expect(second).toEqual(first);
  expect((await money(a)).ledger).toBe(START + 750_000);
  // Like any deposit, it still reaches a frozen account.
  await run(`core.freeze_account(${a.id}, 'uji', 'staff:${staff.fraud_officer}')`);
  expect((await receive(crypto.randomUUID(), a.number, 1_000)).code).toBe("ok");
  const journals = async () => (await sql`select count(*)::int as n from core.journals where bank_id = ${bank.id}`)[0].n;
  const before = await journals();
  expect((await receive(crypto.randomUUID(), "1000000008", 1_000)).code).toBe("recipient_not_found");
  expect((await receive(crypto.randomUUID(), a.number, 0)).code).toBe("invalid_amount");
  expect((await receive(crypto.randomUUID(), a.number, 1_000, "7100000013")).code).toBe("sender_not_found");
  expect(await journals()).toBe(before);
});

test("every fraud rule also watches money that leaves the bank", async () => {
  const rulesOf = async (who: Account) =>
    (await sql`select l.rule from core.fraud_alerts as l join core.fraud_cases as c on c.bank_id = l.bank_id and c.id = l.case_id
      where c.bank_id = ${bank.id} and c.customer_id = ${who.customer} order by l.rule`).map((row) => row.rule);

  const many = person();
  for (const time of ["10:00", "10:01", "10:02", "10:03"]) await send(many, 10_000, "instant", OK, time);
  expect(await rulesOf(many)).toEqual([]);
  await send(many, 10_000, "clearing", OTHER, "10:09:59");
  expect(await rulesOf(many)).toEqual(["many"]);

  const near = person();
  for (const amount of [20_000_000, 24_999_999]) expect((await send(near, amount)).code).toBe("ok");
  expect(await rulesOf(near)).toEqual([]);
  await send(near, 21_000_000, "clearing", OTHER, "13:00");
  expect(await rulesOf(near)).toEqual(["near_limit"]);

  // At night, only someone who already received money is not new.
  const night = person();
  expect((await send(night, 10_000_000, "instant", OK, "23:30")).code).toBe("held");
  expect(await rulesOf(night)).toEqual(["night"]);
  expect((await money(night)).held).toBe(10_002_500);
  const known = person();
  const { transferId } = await send(known, 10_000);
  await answer(transferId!, true);
  expect((await send(known, 10_000_000, "instant", OTHER, "23:30")).code).toBe("held");
  expect((await send(known, 10_000_000, "instant", OK, "23:30")).code).toBe("ok");

  const pin = person();
  await sql`insert into core.pins (bank_id, customer_id, hash, changed_at) values (${bank.id}, ${pin.customer}, 'x', ${sql.unsafe(at("11:30"))})`;
  expect((await send(pin, 10_000_000)).code).toBe("held");
  expect(await rulesOf(pin)).toEqual(["new_pin"]);

  // Money that came from another bank and leaves to another bank.
  const through = person();
  await run(`core.receive_transfer('${crypto.randomUUID()}', '${through.number}', 6000000, 'sungai', '7100000012', '', 'system', ${at("14:00")})`);
  await send(through, 5_399_999, "instant", OK, "14:10");
  expect(await rulesOf(through)).toEqual([]);
  await send(through, 1, "instant", OTHER, "14:20");
  expect(await rulesOf(through)).toEqual(["pass_through"]);
});

test("clearing a case sends a held transfer to the other bank once", async () => {
  const a = person();
  const held = await send(a, 12_000_000, "instant", OK, "23:30");
  const [{ id }] = await sql`select id::int from core.fraud_cases where bank_id = ${bank.id} and customer_id = ${a.customer}`;
  const decide = () => run(`core.decide_case(${id}, 'clear', 'Sudah ditelepon', ${staff.fraud_officer})`);
  expect((await Promise.all([decide(), decide()])).map((r) => r.code)).toEqual(["ok", "ok"]);
  expect(await money(a)).toEqual({ ledger: START - 12_002_500, held: 0 });
  expect(await transfer(held.transferId!)).toMatchObject({ status: "processing", clearing: "sent" });
});

test("the clearing check notices money that no transfer explains", async () => {
  const undo = new Error("undo");
  await sql.begin(async (tx) => {
    await tx`select set_config('app.bank_id', ${bank.id}, true)`;
    const failing = async () => (await tx`select check_key from core.check_books() where not ok`).map((row) => row.check_key);
    expect(await failing()).toEqual([]);
    await tx`select core.post_request('stray-money', 'transfer_out', 'TRF', array[(null, ${bank.accounts[0].id}, 'debit', 5000),
      ('2310', null, 'credit', 5000)]::core.entry[], 'system')`;
    expect(await failing()).toEqual(["clearing_explained"]);
    throw undo;
  }).catch((error) => {
    if (error !== undo) throw error;
  });
});

test("the books are right after all of it", async () => {
  expect(await brokenChecks(bank)).toEqual([]);
});
