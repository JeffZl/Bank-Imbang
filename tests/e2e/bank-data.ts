import type * as Bank from "../../apps/staff/lib/bank";
import { bookChecks } from "../../apps/staff/lib/bank";
import { canOpen } from "../../apps/staff/lib/roles";

/** The page each function belongs to. The server refuses other roles. */
const pageOf: Record<string, string> = {
  approvals: "approvals",
  cash: "cash",
  search_customers: "customers",
  customer: "customers",
  customer_activity: "customers",
  trial_balance: "ledger",
  financial_reports: "ledger",
  journals: "ledger",
  ledger_entries: "ledger",
  journal: "journal",
  fraud_cases: "fraud",
  clearing: "clearing",
  loan_book: "loans",
  loan_application: "loans",
  loan: "loans",
  scheduled_payments: "operations",
  day_closing: "operations",
  audit_log: "audit",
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

const loanOfficer: Bank.PersonRef = { kind: "staff", id: 5, name: "Kartika Notonegoro", role: "loan_officer" };
const loanPlan = { amount: 200_000_000, months: 36, rate: 12, installment: 6_642_862, last: 6_642_850, interest: 39_143_020, total: 239_143_020, firstDue: "2026-02-15" };
export const application = (id: number, over: Partial<Bank.Application> = {}): Bank.Application => ({
  id, status: "review", amount: 200_000_000, months: 36, purpose: "education", appliedOn: "2026-01-15", appliedAt: at, income: 40_000_000,
  note: null, returned: null, reviewedBy: null, reviewedAt: null, account: account(1, long), plan: loanPlan,
  quote: { code: "ok", ...loanPlan, income: 40_000_000, otherDebts: 5_000_000, loanDebts: 1_066_185, ratio: 31.8, maxRatio: 35, fits: true }, loanId: null, ...over,
});
const owed = { number: 2, principal: 159_555_647, interest: 1_105_381, lateFee: 50_000, total: 160_711_028, mayPay: true, dueOn: "2025-12-06" };
export const loan = (id: number, over: Partial<Bank.LoanRow> = {}): Bank.LoanRow => ({
  id, status: "running", amount: 200_000_000, months: 36, rate: 12, installment: 6_642_862, startedOn: "2025-10-06", endedOn: null, writtenOff: null,
  account: "1086548931", accountId: 1, accountStatus: "active", paid: 1, principalLeft: 195_357_138, daysLate: 0, next: owed,
  customer: { id: 1, name: long }, ...over,
});
export const loanDetail = (id: number, over: Partial<Bank.LoanDetail> = {}): Bank.LoanDetail => ({
  ...loan(id, { daysLate: 95 }), payoff: owed, applicationId: 3, payoutJournal: 1, stopDays: 90, inBooks: 196_462_519, request: null, canWriteOff: false,
  schedule: (["paid", "late", "next", "open"] as const).map((status, i) => ({
    number: i + 1, dueOn: "2025-12-06", principal: 159_555_647, interest: 1_105_381, lateFee: i === 1 ? 50_000 : 0, total: 160_661_028,
    balance: 1, paidOn: i ? null : "2025-11-06", settled: i ? null : false, status,
  })),
  payments: [{ id: 1, journalId: 1, reference: "LPY-20260115-000481", kind: "installment", number: 1, total: 160_661_028, paidOn: "2025-11-06" }], ...over,
});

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
  request(5, {
    kind: "close_account",
    requestedBy: { kind: "staff", id: 1, name: "Ratna Kusumadewi", role: "customer_service" },
    from: null,
    account: account(1, long),
    data: { reason: "Diminta nasabah" },
  }),
  request(6, {
    kind: "unfreeze",
    amount: 0,
    requestedBy: { kind: "staff", id: 4, name: "Surya Darmawangsa", role: "fraud_officer" },
    from: null,
    to: null,
    account: account(4, long, "frozen"),
    data: { reason: "Sudah dikonfirmasi lewat telepon" },
  }),
  request(7, {
    transferKind: "high_value",
    fee: 25_000,
    amount: 1_250_000_000,
    to: { name: long, number: "7200000029", bank: "Bank Karang" },
  }),
  request(4, {
    kind: "reversal",
    requestedBy: { kind: "staff", id: 6, name: "Dewi Anggraini", role: "finance" },
    from: null,
    to: null,
    data: { reason: "Salah rekening tujuan" },
    target: { id: 1, reference: "TRF-20260115-000481", kind: "transfer" },
  }),
  request(11, {
    kind: "loan_payout", amount: 200_000_000, requestedBy: loanOfficer, from: null, to: null, note: null, account: account(1, long),
    data: {}, application: application(2, { status: "waiting", note: "Penghasilan sudah diperiksa lewat telepon", reviewedBy: loanOfficer, reviewedAt: at }),
  }),
  request(12, {
    kind: "loan_write_off", amount: 196_462_519, requestedBy: loanOfficer, from: null, to: null, note: null, account: account(1, long),
    data: { reason: "Tidak dapat dihubungi sejak Oktober" }, loan: loan(1, { daysLate: 95 }),
  }),
];
const decided = [
  request(9, { status: "approved", decidedBy: supervisor, decidedAt: at, journalId: 1 }),
  request(10, { status: "failed", decidedBy: supervisor, decidedAt: at, reason: "insufficient_funds" }),
];

const transfer = (id: number, status: Bank.Activity["status"]) => ({
  id, amount: 24_000_000, at, status, to: long, toBank: id % 2 ? "Bank Karang" : null, posted: status === "completed",
});
export const fraudCase = (id: number, over: Partial<Bank.FraudCase> = {}): Bank.FraudCase => ({
  id,
  status: "open",
  openedAt: at,
  customer: { id: 1, name: long, cif: "CIF000001" },
  decidedBy: { kind: "system" },
  decidedAt: null,
  note: null,
  held: 1_250_000_000,
  accounts: [account(1, long)],
  // Every rule, so the longest list is the one that is checked.
  alerts: (["night", "many", "near_limit", "new_device", "new_pin", "pass_through"] as const).map((rule, i) => ({
    id: i, rule, at, transfers: [transfer(i * 2, i ? "completed" : "held"), transfer(i * 2 + 1, "completed")],
  })),
  ...over,
});
const decidedCases = [
  fraudCase(8, { status: "frozen", held: 0, accounts: [account(1, long, "frozen")], note: "Nomor telepon tidak aktif", decidedAt: at,
    decidedBy: { kind: "staff", id: 4, name: "Surya Darmawangsa", role: "fraud_officer" } }),
  fraudCase(7, { status: "cleared", held: 0, note: "Pembayaran rutin", decidedAt: at }),
];
const numbers: Bank.FraudNumbers = {
  large_from: "10000000", many_count: "5", many_minutes: "10", night_from: "23:00", night_to: "05:00",
  near_from: "20000000", near_count: "3", new_minutes: "60", pass_from: "5000000", pass_percent: "90", pass_minutes: "30",
};
const run = (kind: "load" | "tap"): Bank.ProofRun => ({
  id: 1, kind, startedAt: at, finishedAt: at, succeeded: kind === "tap" ? 1 : 941, refused: kind === "tap" ? 0 : 59, other: 0,
  journals: kind === "tap" ? 1 : 941, journalId: 1, seconds: 9.4, totalBefore: 20_902_865_000, totalAfter: 20_902_865_000,
});
export const proof: Bank.Proof = { size: 1000, retryAt: null, load: run("load"), tap: run("tap") };

const officer: Bank.PersonRef = { kind: "staff", id: 4, name: "Surya Darmawangsa", role: "fraud_officer" };
const entry = (id: number, action: string, target: Bank.AuditEntry["target"], after: Bank.AuditEntry["after"] = null, before: Bank.AuditEntry["before"] = null): Bank.AuditEntry =>
  ({ id, at, by: officer, action, target, before, after });
const who = { kind: "customer", id: 1, label: long, customerId: 1 };
const what = { kind: "account", id: 1, label: `${long}, 1086548931`, customerId: 1 };
/** Every action the bank records. */
const auditEntries = [
  entry(1, "customer.viewed", who),
  entry(2, "account.status", what, { status: "frozen", reason: "Nomor telepon tidak aktif sejak tiga hari yang lalu" }, { status: "active" }),
  entry(3, "request.created", { kind: "request", id: 1, label: long }, { kind: "transfer", amount: 1_250_000_000 }),
  entry(4, "request.failed", { kind: "request", id: 1, label: long }, { kind: "close_account", amount: 0, reason: "insufficient_funds" }),
  entry(5, "alert.raised", { kind: "case", id: 1, label: long, customerId: 1 }, { rule: "pass_through" }),
  entry(6, "journal.posted", { kind: "journal", id: 1, label: "DEP-20260115-000481" }, { kind: "cash_deposit", amount: 500_000 }),
  entry(7, "session.person", { kind: "staff", id: 2, label: "Bayu Adiputra", role: "teller" }),
  entry(8, "proof.finished", { kind: "proof", id: 1 }, { kind: "load", succeeded: 941, refused: 59 }),
  entry(13, "day.closed", { kind: "day", label: "2026-01-31" }, { until: "2026-01-31" }),
  entry(9, "schedules.run", { kind: "schedules", id: 0 }, { succeeded: 12, refused: 1 }),
  entry(10, "limit.changed", who, { daily: 1_250_000_000 }, { daily: null }),
  entry(11, "limit.changed", who, { daily: null }, { daily: 1_250_000_000 }),
  entry(12, "card.limits", who, { each: 9_000_000, daily: 20_000_000 }, { each: 5_000_000, daily: 10_000_000 }),
  ...["request.approved", "request.rejected", "request.expired", "journal.reversed", "account.opened", "case.cleared", "case.frozen",
    "customer.registered", "pin.locked", "pin.changed", "pin.reset", "device.added", "device.removed", "transfer.expired", "proof.started", "batch.sent", "transfer.asked", "card.blocked", "card.unblocked",
  ].map((action, i) => entry(20 + i, action, who)),
];

export const clearingItem = (id: number, status: Bank.ClearingItem["status"], over: Partial<Bank.ClearingItem> = {}): Bank.ClearingItem => ({
  id, status, kind: (["instant", "clearing", "high_value"] as const)[id % 3], amount: 1_250_000_000, fee: 2_500, from: account(1, long),
  to: { name: long, number: "7300000044", bank: "Bank Rimba" }, createdAt: at, sentAt: status === "waiting" ? null : at,
  answeredAt: status === "accepted" || status === "rejected" ? at : null, askedAt: null, askedBy: null, asking: false, batch: null,
  journalId: 1, closingJournalId: null, ...over,
});
const clearing: Bank.Clearing = {
  at, canAct: false, balance: 6_250_000_000, explained: 6_250_000_000,
  open: [clearingItem(1, "stuck"), clearingItem(2, "sent", { asking: true }), clearingItem(3, "sent"), clearingItem(4, "waiting"), clearingItem(5, "waiting")],
  closed: [clearingItem(6, "accepted"), clearingItem(7, "rejected")],
  incoming: [{ id: 8, amount: 1_250_000_000, at, from: { name: long, number: "7100000088", bank: "Bank Sungai" }, to: account(1, long), journalId: 1 }],
  batches: [{ id: 1, reference: "KLR-20260115-000001", at, items: 12, total: 11_250_000_000, by: { kind: "staff", id: 7, name: "Raden Ayu Kusumaningtyas", role: "operations" } }],
};

const schedule = (id: number, over: Partial<Bank.Schedule> = {}): Bank.Schedule => ({
  id, kind: "internal", amount: 24_999_999, note: "", repeat: "monthly", nextDate: "2026-01-15", status: "active", lastDate: null, lastCode: null,
  lastTransferId: null, from: account(1, long), to: { name: long, number: "1086548932", bank: null }, ...over,
});
const schedules: Bank.Schedules = {
  at, date: "2026-01-15", canAct: false,
  due: [schedule(1), schedule(2, { kind: "instant", to: { name: long, number: "7300000044", bank: "Bank Rimba" }, repeat: "once" })],
  next: [schedule(3, { nextDate: "2026-02-28", kind: "clearing", to: { name: long, number: "7300000044", bank: "Bank Karang" } })],
  ran: [
    schedule(4, { lastDate: "2026-01-14", lastCode: "ok", lastTransferId: 1, repeat: "weekly", nextDate: "2026-01-21" }),
    schedule(5, { lastDate: "2026-01-14", lastCode: "insufficient_funds", repeat: "once", nextDate: null, status: "finished" }),
  ],
};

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
const periods = (day: number, month: number, year: number) => ({ day, month, year });
export const reports: Bank.FinancialReports = {
  at, date: "2026-01-14", firstDate: "2025-10-18", lastDate: "2026-01-14",
  balance: {
    accounts: [
      { code: "1010", key: "vault_cash", type: "asset", amount: 125_902_865_000 },
      { code: "1110", key: "central_bank", type: "asset", amount: 1_019_976_450_000 },
      { code: "1210", key: "loans", type: "asset", amount: 0 },
      { code: "2030", key: "time_deposits", type: "liability", amount: 1_120_902_865_000 },
      { code: "3010", key: "starting_capital", type: "equity", amount: 25_000_000_000 },
    ],
    assets: 1_145_879_315_000, liabilities: 1_120_902_865_000, profitBefore: -20_103_416, profitYear: -3_446_584,
    equity: 24_976_450_000, liabilitiesAndEquity: 1_145_879_315_000,
  },
  result: {
    accounts: [
      { code: "4010", key: "transfer_fees", type: "income", ...periods(0, 140_400, 140_400) },
      { code: "4050", key: "deposit_penalties", type: "income", ...periods(50_000, 1_250_000_000, 1_250_000_000) },
      { code: "5010", key: "interest_paid", type: "expense", ...periods(68_020, 1_253_586_984, 1_253_586_984) },
    ],
    income: periods(50_000, 1_250_140_400, 1_250_140_400), expense: periods(68_020, 1_253_586_984, 1_253_586_984),
    profit: periods(-18_020, -3_446_584, -3_446_584),
  },
};
/** A closing that stopped at the books, unless told otherwise. */
export const dayClosing = (rest: Partial<Bank.DayClosing> = {}): Bank.DayClosing => ({
  at, canAct: true, date: "2026-01-31", status: "closing", monthEnd: "2026-01-31", tellers: [], waiting: 0,
  run: {
    date: "2026-01-31", until: "2026-01-31", status: "failed", by: { kind: "staff", id: 7, name: long, role: "operations" },
    steps: {
      requests: { status: "done", result: { expired: 2 } },
      clearing: { status: "done", result: { items: 12, amount: 11_250_000_000 } },
      payments: { status: "done", result: { done: 14, failed: 2, deposits: { matured: 3, renewed: 12, waiting: 1 }, loans: { paid: 214, missed: 12 } } },
      interest: { status: "done", result: { accounts: 1_284, amount: 113_425_600, loans: 98_630_136 } },
      month_end: { status: "done", result: { interest: 3_402_768_000, tax: 680_553_600, fees: 12_840_000, feesWaived: 3, rounding: -640 } },
      dormant: { status: "done", result: { accounts: 0 } },
      books: { status: "failed", result: { reason: "books_do_not_match", checks: ["balances_match_entries", "accounts_match_control"] } },
    },
  },
  months: [
    { date: "2026-01-31", interest: 3_402_768_000, tax: 680_553_600, fees: 12_840_000, feesWaived: 3 },
    { date: "2025-12-31", interest: 3_398_112_000, tax: 679_622_400, fees: 12_830_000, feesWaived: 3 },
  ],
  ...rest,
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
        ...(["supervisor", "teller", "finance", "customer_service", "fraud_officer", "loan_officer"].includes(role) ? { requests: requests.slice(0, 2) } : {}),
        ...(role === "teller" ? { drawer } : {}),
        ...(role === "finance" ? { journalsToday: 27 } : {}),
        ...(role === "loan_officer" ? { toReview: 2, applications: [application(1), application(5, { purpose: "home" })], overdueLoans: 3 } : {}),
        ...(role === "operations" ? { waitingForBatch: 2, stuck: [clearingItem(1, "stuck")], schedulesDue: 3 } : {}),
        ...(role === "customer_service" ? { newAccounts: [account(1, long)] } : {}),
        ...(role === "fraud_officer" ? { frozen: [account(4, long, "frozen")], openCases: 1, cases: [fraudCase(1)] } : {}),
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
        demoPin: true,
        openCase: ["fraud_officer", "supervisor", "auditor"].includes(role) ? 1 : null,
        dailyLeft: 100_000_000,
        ownLimit: 1_250_000_000,
        card: {
          number: "5356", expiresOn: "2029-01-15", status: "blocked", blockedBy: "staff", limitEach: 10_000_000, limitDaily: 20_000_000,
          usedToday: 7_250_000, account: "1086548931",
        },
        loans: [loan(1, { daysLate: 95 }), loan(2, { status: "written_off", endedOn: "2026-01-15" })],
        canSeeLoans: ["loan_officer", "supervisor", "auditor"].includes(role),
        application: { id: 1, amount: 200_000_000, months: 36, purpose: "education", appliedOn: "2026-01-15" },
        accounts: (["active", "frozen", "active", "active"] as const).map((status, id) => ({
          id,
          number: "1086548931",
          product: (["savings", "current", "goal", "deposit"] as const)[id],
          goal: id === 2 ? "Liburan keluarga ke Bromo dan Banyuwangi" : null,
          deposit: id === 3 ? { months: 12, rate: 3.25, maturesOn: "2026-12-31", atMaturity: "renew_principal" as const } : null,
          status,
          ledger: 1_250_000_000,
          held: 50_000_000,
          available: 1_199_950_000,
        })),
        requests: requests.slice(0, 1),
        history: [
          { id: 1, at, action: "account.status", by: supervisor, account: "1086548931", after: { status: "frozen", reason: "Diminta nasabah" } },
          { id: 4, at, action: "card.blocked", by: supervisor, account: null, after: { reason: "Kartu hilang di stasiun" } },
          { id: 3, at, action: "pin.changed", by: { kind: "customer", id: 1, name: long }, account: null, after: null },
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
          day: "2026-01-31",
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
        clearing: { status: "rejected", bank: "Bank Karang", sent: null, closed: { id: 2, reference: "RTN-20260115-000482" } },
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
    fraud_cases: ({ p_open }) =>
      ok({ items: p_open ? [fraudCase(1)] : decidedCases, next: null, canDecide: role === "fraud_officer", rules: numbers, frozen: [account(4, long, "frozen")] }),
    loan_book: ({ p_view }) =>
      ok<Bank.LoanBook>({
        at, toReview: 2, next: null,
        levels: ([0, 1, 2, 3, 4] as const).map((level) => ({ level, loans: 1_284, principal: 195_357_138_000 })),
        ...(p_view === "applications"
          ? { applications: [application(1), application(2, { status: "waiting" })] }
          : p_view === "decided"
            ? { applications: [application(3, { status: "approved", quote: null, loanId: 1 }), application(4, { status: "rejected", quote: null })] }
            : p_view === "ended"
              ? { loans: [loan(3, { status: "paid", next: null }), loan(4, { status: "written_off", next: null })] }
              : { loans: [loan(1, { daysLate: 95 }), loan(2)] }),
      }),
    loan_application: ({ p_id }) =>
      ok<Bank.ApplicationDetail>({
        ...application(Number(p_id), p_id === 1 ? { returned: "insufficient_funds" } : { status: "rejected", quote: null, reviewedBy: officer, reviewedAt: at, note: "Penghasilan tidak cukup" }),
        canReview: role === "loan_officer" && p_id === 1, requestId: null, accounts: [account(1, long), account(4, long, "frozen")], loans: [loan(1)],
      }),
    loan: ({ p_id }) => ok(loanDetail(Number(p_id), { canWriteOff: role === "loan_officer" })),
    clearing: () => ok({ ...clearing, canAct: role === "operations" }),
    scheduled_payments: () => ok({ ...schedules, canAct: role === "operations" }),
    day_closing: () => ok({ ...dayClosing(), canAct: role === "operations" }),
    financial_reports: () => ok(reports),
    audit_log: () => ok({ items: auditEntries, next: 99 }),
    proof: () => ok(proof),
    check_books: () =>
      ok<Bank.Books>({
        at,
        journals: 2_631,
        checks: bookChecks.map((key, i) => ({ key, ok: i !== 4, left: 20_902_865_000, right: i === 4 ? 20_902_864_000 : 20_902_865_000, problems: i === 4 ? 1 : 0 })),
      }),
    close_drawer: () => ({ code: "held", requestId: 5 }),
  };
  for (const [name, page] of Object.entries(pageOf)) {
    if (!canOpen(page, roleRef)) answers[name] = () => ({ code: "not_allowed" });
  }
  return answers;
}
