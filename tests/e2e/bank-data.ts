import type * as Bank from "../../apps/staff/lib/bank";
import { canOpen } from "../../apps/staff/lib/roles";

/** The page each function belongs to. The server refuses other roles. */
const pageOf: Record<string, string> = {
  approvals: "approvals",
  cash: "cash",
  search_customers: "customers",
  customer: "customers",
  customer_activity: "customers",
  trial_balance: "ledger",
  journals: "ledger",
  ledger_entries: "ledger",
  journal: "journal",
};

// Long names and large amounts, so a page that fits these fits everything.
const at = "2026-01-15T03:42:00Z";
const long = "Raden Ayu Kusumaningtyas Wulandari";
const teller: Bank.PersonRef = { kind: "staff", id: 2, name: "Bayu Adiputra", role: "teller" };
const supervisor: Bank.PersonRef = { kind: "staff", id: 3, name: "Lina Hartati", role: "supervisor" };

export const account = (id: number, name: string, status: Bank.AccountStatus = "active"): Bank.AccountRef => ({
  id,
  number: `108654893${id}`,
  product: "savings",
  status,
  customerId: id,
  name,
  available: 125_750_000,
});

export const request = (id: number, over: Partial<Bank.BankRequest> = {}): Bank.BankRequest => ({
  id,
  kind: "transfer",
  status: "pending",
  amount: 50_000_000,
  requestedBy: { kind: "customer", id: 1, name: long },
  requestedAt: at,
  expiresAt: "2026-01-15T05:42:00Z",
  decidedBy: null,
  decidedAt: null,
  reason: null,
  journalId: null,
  data: {},
  from: account(1, long),
  to: account(2, "Sari Wijaya"),
  note: "Uang muka ruko",
  account: null,
  target: null,
  ...over,
});

const row = (id: number, kind: Bank.JournalKind, over: Partial<Bank.JournalRow> = {}): Bank.JournalRow => ({
  id,
  reference: `TRF-20260115-00048${id}`,
  kind,
  date: "2026-01-15",
  at,
  total: 1_250_000_000,
  by: teller,
  status: "posted",
  party: `${long} → Sari Wijaya`,
  ...over,
});
const rows = [row(1, "transfer"), row(2, "cash_deposit", { status: "reversed" }), row(3, "vault_transfer", { party: null })];

export const requests = [
  request(1),
  request(2, {
    kind: "cash_deposit",
    requestedBy: teller,
    from: null,
    to: null,
    account: account(1, long),
  }),
  request(3, {
    kind: "drawer_close",
    requestedBy: teller,
    from: null,
    to: null,
    amount: 20_000,
    data: { expected: 492_415_000, counted: 492_395_000 },
  }),
  request(4, {
    kind: "reversal",
    requestedBy: { kind: "staff", id: 6, name: "Dewi Anggraini", role: "finance" },
    from: null,
    to: null,
    data: { reason: "Salah rekening tujuan" },
    target: { id: 1, reference: "TRF-20260115-000481", kind: "transfer" },
  }),
];
const decided = [
  request(9, { status: "approved", decidedBy: supervisor, decidedAt: at, journalId: 1 }),
  request(10, { status: "failed", decidedBy: supervisor, decidedAt: at, reason: "insufficient_funds" }),
];

const drawer: Bank.Drawer = {
  id: 1,
  teller,
  status: "open",
  date: "2026-01-15",
  openedAt: at,
  closedAt: null,
  cash: 492_415_000,
  entries: 4,
  count: null,
};
const drawers: Bank.Drawer[] = [
  drawer,
  { ...drawer, id: 2, status: "closed", cash: 0, count: { expected: 503_585_000, counted: 503_565_000, difference: -20_000, status: "accepted" } },
];

const line = (id: number, name: string | null, amount: number): Bank.JournalLine => ({
  id,
  code: name ? "2010" : "4010",
  key: name ? "savings" : "transfer_fees",
  name,
  number: name ? "1086548931" : null,
  customerId: name ? 1 : null,
  amount,
});
const gl: Bank.TrialBalance["accounts"] = [
  { code: "1010", key: "vault_cash", type: "asset", debit: 25_902_865_000, credit: 0 },
  { code: "2010", key: "savings", type: "liability", debit: 0, credit: 20_902_865_000 },
  { code: "3010", key: "starting_capital", type: "equity", debit: 0, credit: 5_000_000_000 },
  { code: "4010", key: "transfer_fees", type: "income", debit: 0, credit: 0 },
  { code: "5010", key: "interest_paid", type: "expense", debit: 0, credit: 0 },
];

/** Answers to the functions that only read, for whichever role asks. */
export function bankAnswers(role: string): Record<string, (args: Record<string, unknown>) => object> {
  const ok = <T extends object>(value: T) => ({ code: "ok", ...value });
  const roleRef = role as Bank.StaffHome["role"];
  const answers: ReturnType<typeof bankAnswers> = {
    staff_home: () =>
      ok<Bank.StaffHome>({
        at,
        role: roleRef,
        ...(role === "supervisor" ? { waiting: 4, openDrawers: 1 } : {}),
        ...(["supervisor", "teller", "finance"].includes(role) ? { requests: requests.slice(0, 2) } : {}),
        ...(role === "teller" ? { drawer } : {}),
        ...(role === "finance" ? { journalsToday: 27 } : {}),
        ...(role === "customer_service" ? { newAccounts: [account(1, long)] } : {}),
        ...(role === "fraud_officer" ? { frozen: [account(4, long, "frozen")] } : {}),
      }),
    approvals: ({ p_waiting }) =>
      ok({ items: p_waiting ? requests : decided, next: null, canDecide: role === "supervisor", at }),
    cash: () =>
      ok<Bank.Cash>({
        role: roleRef,
        approvalFrom: 25_000_000,
        drawer: role === "teller" ? drawer : null,
        entries: role === "teller" ? rows : [],
        waiting: requests.slice(1, 3),
        ...(role === "teller" ? {} : { vault: 25_902_865_000 }),
        drawers,
      }),
    search_customers: ({ p_search }) =>
      ok({
        items: (p_search === "tidak ada"
          ? []
          : [1, 2, 3].map((id) => ({
              id,
              cif: `CIF00000${id}`,
              name: id === 1 ? long : "Budi Santoso",
              status: "active",
              accounts: [
                { number: "1086548931", product: "savings", status: "active" },
                { number: "1086548932", product: "current", status: id === 3 ? "frozen" : "active" },
              ],
            }))) satisfies Bank.CustomerRow[],
        next: null,
        canRegister: role === "customer_service",
      }),
    customer: () =>
      ok<Bank.Customer>({
        role: roleRef,
        id: 1,
        name: long,
        cif: "CIF000001",
        status: "active",
        birthDate: "1988-06-26",
        nationalId: "00••••••••••1326",
        playable: true,
        dailyLeft: 100_000_000,
        accounts: (["active", "frozen"] as const).map((status, id) => ({
          id,
          number: "1086548931",
          product: id ? "current" : "savings",
          status,
          ledger: 1_250_000_000,
          held: 50_000_000,
          available: 1_199_950_000,
        })),
        requests: requests.slice(0, 1),
        history: [
          { id: 1, at, action: "account.status", by: supervisor, account: "1086548931", after: { status: "frozen", reason: "Diminta nasabah" } },
          { id: 2, at, action: "customer.registered", by: { kind: "system" }, account: null, after: null },
        ],
      }),
    customer_activity: () =>
      ok({
        items: (["completed", "held", "returned"] as const).map((status, id) => ({
          id: `l${id}`,
          slip: `t${id}`,
          kind: "transfer",
          direction: id ? "out" : "in",
          amount: 1_250_000_000,
          party: long,
          note: "Uang muka ruko",
          status,
          at,
          account: "1086548931",
        })) satisfies Bank.Activity[],
        next: null,
      }),
    new_identity: () => ok({ name: long, birthDate: "1988-06-26", nationalId: "0068717079161326" }),
    trial_balance: () =>
      ok<Bank.TrialBalance>({
        date: "2026-01-15",
        firstDate: "2025-10-18",
        lastDate: "2026-01-15",
        accounts: gl,
        totalDebit: 25_902_865_000,
        totalCredit: 25_902_865_000,
      }),
    journals: () => ok({ items: rows, next: null }),
    ledger_entries: () =>
      ok<Bank.LedgerEntries>({
        account: { code: "1020", key: "teller_cash", type: "asset", customer: null },
        balance: 1_250_000_000,
        entries: (["debit", "credit"] as const).map((side, id) => ({
          id,
          journalId: 1,
          reference: "TRF-20260115-000481",
          kind: "transfer",
          at,
          date: "2026-01-15",
          side,
          amount: 1_250_000_000,
          balance: 1_250_000_000,
          name: long,
        })),
        next: null,
      }),
    journal: () =>
      ok<Bank.Journal>({
        ...row(1, "transfer"),
        approvedBy: supervisor,
        note: "Uang muka ruko",
        reversalOf: null,
        reversedBy: null,
        reversal: role === "finance" ? "ok" : null,
        canOpenLedger: role === "finance",
        debit: [line(1, long, 1_250_002_500)],
        credit: [line(2, "Sari Wijaya", 1_250_000_000), line(3, null, 2_500)],
        totalDebit: 1_250_002_500,
        totalCredit: 1_250_002_500,
      }),
    find_account: ({ p_number }) =>
      String(p_number).startsWith("108")
        ? ok({ account: account(1, long) })
        : { code: "invalid_number" },
    review_counter: ({ p_amount }) =>
      ok<Bank.CounterReview>({
        account: account(1, long),
        to: null,
        amount: Number(p_amount),
        fee: 0,
        total: Number(p_amount),
        review: Number(p_amount) >= 25_000_000,
      }),
    review_count: () => ok({ expected: 492_415_000, counted: 100_000, difference: -492_315_000 }),
    close_drawer: () => ({ code: "held", requestId: 5 }),
  };
  for (const [name, page] of Object.entries(pageOf)) {
    if (!canOpen(page, roleRef)) answers[name] = () => ({ code: "not_allowed" });
  }
  return answers;
}
