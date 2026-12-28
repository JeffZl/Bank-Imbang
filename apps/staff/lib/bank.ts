import type { Role } from "@/lib/roles";

// What the api functions answer with. Amounts are whole rupiah.

export type PersonRef =
  | { kind: "staff"; id: number; name: string; role: Role }
  | { kind: "customer"; id: number; name: string }
  | { kind: "system" };

export type Product = "savings" | "current" | "goal" | "deposit";
export type AccountStatus = "pending" | "active" | "frozen" | "dormant" | "closed";

export type AccountRef = {
  id: number;
  number: string;
  product: Product;
  status: AccountStatus;
  customerId: number;
  name: string;
  available: number;
};

/** Someone at another bank. */
export type OtherParty = { name: string; number: string; bank: string };
export type TransferMethod = "instant" | "clearing" | "high_value";

export type RequestKind =
  | "transfer"
  | "cash_deposit"
  | "cash_withdrawal"
  | "reversal"
  | "vault_transfer"
  | "drawer_close"
  | "unfreeze"
  | "close_account";
export type RequestStatus = "pending" | "approved" | "rejected" | "failed" | "expired";

export type BankRequest = {
  id: number;
  kind: RequestKind;
  status: RequestStatus;
  amount: number;
  requestedBy: PersonRef;
  requestedAt: string;
  expiresAt: string | null;
  decidedBy: PersonRef | null;
  decidedAt: string | null;
  /** The supervisor's words, or a code when the approval failed. */
  reason: string | null;
  journalId: number | null;
  data: { direction?: "open" | "top_up" | "return"; reason?: string; expected?: number; counted?: number };
  from: AccountRef | null;
  to: AccountRef | OtherParty | null;
  /** Only for transfers. */
  transferKind?: "internal" | TransferMethod;
  fee?: number;
  note: string | null;
  account: AccountRef | null;
  target: { id: number; reference: string; kind: JournalKind } | null;
};

export type JournalKind =
  | "opening"
  | "vault_transfer"
  | "drawer_close"
  | "cash_deposit"
  | "cash_withdrawal"
  | "transfer"
  | "reversal"
  | "account_close"
  | "transfer_out"
  | "transfer_settled"
  | "transfer_return"
  | "transfer_in"
  | "bill_payment"
  | "card_purchase"
  | "goal_in"
  | "goal_out"
  | "interest_accrual"
  | "interest"
  | "account_fee"
  | "deposit_in"
  | "deposit_out";
export const journalKinds = [
  "transfer",
  "transfer_out",
  "transfer_settled",
  "transfer_return",
  "transfer_in",
  "bill_payment",
  "card_purchase",
  "goal_in",
  "goal_out",
  "deposit_in",
  "deposit_out",
  "interest",
  "interest_accrual",
  "account_fee",
  "cash_deposit",
  "cash_withdrawal",
  "vault_transfer",
  "drawer_close",
  "reversal",
  "account_close",
  "opening",
] as const satisfies JournalKind[];

export type JournalRow = {
  id: number;
  reference: string;
  kind: JournalKind;
  date: string;
  at: string;
  total: number;
  by: PersonRef;
  status: "posted" | "reversed";
  party: string | null;
};

export type GlKey =
  | "vault_cash" | "teller_cash" | "central_bank" | "loans" | "interest_receivable"
  | "savings" | "current_accounts" | "time_deposits" | "outgoing_clearing" | "interest_payable" | "tax_payable"
  | "starting_capital" | "retained_earnings"
  | "transfer_fees" | "account_fees" | "loan_interest" | "cash_overages" | "deposit_penalties"
  | "interest_paid" | "cash_shortages" | "loan_losses";
export type GlType = "asset" | "liability" | "equity" | "income" | "expense";

export type JournalLine = {
  id: number;
  code: string;
  key: GlKey;
  name: string | null;
  number: string | null;
  customerId: number | null;
  amount: number;
};

type JournalLink = { id: number; reference: string };
export type Journal = JournalRow & {
  approvedBy: PersonRef | null;
  note: string | null;
  /** The other half of a transfer that went through clearing. */
  clearing: { status: "waiting" | "sent" | "accepted" | "rejected"; bank: string; sent: JournalLink | null; closed: JournalLink | null } | null;
  reversalOf: JournalLink | null;
  reversedBy: JournalLink | null;
  /** For finance: "ok" when a reversal can be requested, or why not. */
  reversal: string | null;
  canOpenLedger: boolean;
  debit: JournalLine[];
  credit: JournalLine[];
  totalDebit: number;
  totalCredit: number;
};

export type Drawer = {
  id: number;
  teller: PersonRef;
  status: "open" | "counting" | "closed";
  date: string;
  openedAt: string;
  closedAt: string | null;
  cash: number;
  entries: number;
  count: { expected: number; counted: number; difference: number; status: "waiting" | "accepted" | "refused" } | null;
};

export type StaffHome = {
  at: string;
  role: Role;
  waiting?: number;
  requests?: BankRequest[];
  openDrawers?: number;
  drawer?: Drawer | null;
  journalsToday?: number;
  newAccounts?: AccountRef[];
  frozen?: AccountRef[];
  waitingForBatch?: number;
  stuck?: ClearingItem[];
  schedulesDue?: number;
  openCases?: number;
  cases?: FraudCase[];
};

export type Cash = {
  role: Role;
  approvalFrom: number;
  drawer: Drawer | null;
  entries: JournalRow[];
  waiting: BankRequest[];
  vault?: number;
  drawers: Drawer[];
};

export type CustomerRow = {
  id: number;
  cif: string;
  name: string;
  status: "pending" | "active" | "closed";
  accounts: { number: string; product: Product; status: AccountStatus }[];
};

export type Customer = {
  role: Role;
  id: number;
  name: string;
  cif: string;
  status: CustomerRow["status"];
  birthDate: string;
  nationalId: string;
  playable: boolean;
  /** Whether the PIN shown on screen still works. */
  demoPin: boolean | null;
  /** Only for those who may know why: the fraud case that waits for a decision. */
  openCase: number | null;
  dailyLeft: number;
  /** What the customer allows themselves in one day. Null: no limit of their own. */
  ownLimit: number | null;
  card: Card | null;
  accounts: {
    id: number;
    number: string;
    product: Product;
    /** The name of a savings goal. */
    goal: string | null;
    /** The term of a time deposit. The rate is in percent a year. */
    deposit: { months: number; rate: number; maturesOn: string; atMaturity: "payout" | "renew_principal" | "renew_all" } | null;
    status: AccountStatus;
    ledger: number;
    held: number;
    available: number;
  }[];
  requests: BankRequest[];
  history: {
    id: number;
    at: string;
    action:
      | "customer.registered" | "account.opened" | "account.status"
      | "pin.locked" | "pin.changed" | "pin.reset"
      | "device.added" | "device.removed"
      | "card.blocked" | "card.unblocked" | "card.limits" | "limit.changed";
    by: PersonRef;
    account: string | null;
    after: { status?: AccountStatus; product?: Product; reason?: string } | null;
  }[];
};

export type Card = {
  /** Only the last four digits. */
  number: string;
  expiresOn: string;
  status: "active" | "blocked";
  blockedBy: "customer" | "staff" | null;
  limitEach: number;
  limitDaily: number;
  usedToday: number;
  account: string;
};

export type Schedule = {
  id: number;
  kind: "internal" | "instant" | "clearing";
  amount: number;
  note: string;
  repeat: "once" | "weekly" | "monthly";
  nextDate: string | null;
  status: "active" | "finished" | "cancelled";
  lastDate: string | null;
  /** "ok", "held", or why it was refused. */
  lastCode: string | null;
  lastTransferId: number | null;
  from: Omit<AccountRef, "available">;
  to: { name: string; number: string; bank: string | null };
};
/** In the order they run. */
export const closingSteps = ["requests", "clearing", "payments", "interest", "month_end", "dormant", "books", "next_day"] as const;
export type ClosingStep = (typeof closingSteps)[number];
/** What a step did. Each step fills in its own part. */
export type StepResult = Partial<
  Record<"expired" | "items" | "amount" | "done" | "failed" | "accounts" | "interest" | "tax" | "fees" | "feesWaived" | "rounding", number>
> & {
  skipped?: boolean;
  date?: string;
  /** Time deposits that reached their last day. */
  deposits?: { matured: number; renewed: number; waiting: number };
  /** How many checks agreed, or which ones did not. */
  checks?: number | (typeof bookChecks)[number][];
  reason?: string;
};
export type DayClosing = {
  at: string;
  canAct: boolean;
  date: string;
  status: "open" | "closing";
  monthEnd: string;
  /** Tellers whose drawer is still open. */
  tellers: string[];
  waiting: number;
  run: {
    date: string;
    until: string;
    status: "running" | "failed" | "done";
    by: PersonRef;
    steps: Partial<Record<ClosingStep, {
      status: "done" | "failed";
      result: StepResult;
    }>>;
  } | null;
  months: { date: string; interest: number; tax: number; fees: number; feesWaived: number }[];
};

export type Schedules = { at: string; date: string; canAct: boolean; due: Schedule[]; next: Schedule[]; ran: Schedule[] };

export type Activity = {
  id: string;
  slip: string;
  kind: JournalKind | "interest_tax";
  /** The bank's date, which can run ahead of the clock. */
  day: string;
  direction: "in" | "out";
  amount: number;
  party: string | null;
  note: string;
  status: "held" | "processing" | "completed" | "rejected" | "returned" | "expired";
  at: string;
  account: string;
};

export type CounterKind = "cash_deposit" | "cash_withdrawal" | "transfer";
export type CounterReview = {
  account: AccountRef;
  to: Omit<AccountRef, "available"> | null;
  amount: number;
  fee: number;
  total: number;
  /** True when a supervisor decides before the money moves. */
  review: boolean;
};

export type TrialBalance = {
  date: string;
  firstDate: string;
  lastDate: string;
  accounts: { code: string; key: GlKey; type: GlType; debit: number; credit: number }[];
  totalDebit: number;
  totalCredit: number;
};

export const reportPeriods = ["day", "month", "year"] as const;
export type ReportPeriod = (typeof reportPeriods)[number];
/** Of a closed day. Costs and assets count as debits, everything else as credits. */
export type FinancialReports = {
  at: string;
  date: string;
  firstDate: string;
  lastDate: string;
  balance: {
    accounts: { code: string; key: GlKey; type: "asset" | "liability" | "equity"; amount: number }[];
    assets: number;
    liabilities: number;
    /** The books stay open at the end of a year, so profit is shown beside the capital. */
    profitBefore: number;
    profitYear: number;
    equity: number;
    liabilitiesAndEquity: number;
  };
  /** The day itself, and from the start of its month and year up to it. */
  result: {
    accounts: ({ code: string; key: GlKey; type: "income" | "expense" } & Record<ReportPeriod, number>)[];
  } & Record<"income" | "expense" | "profit", Record<ReportPeriod, number>>;
};

export type LedgerEntries = {
  account: { code: string; key: GlKey; type: GlType; customer: Omit<AccountRef, "available"> | null };
  balance: number;
  entries: {
    id: number;
    journalId: number;
    reference: string;
    kind: JournalKind;
    at: string;
    date: string;
    side: "debit" | "credit";
    amount: number;
    balance: number;
    name: string | null;
  }[];
  next: number | null;
};

export const fraudRules = ["many", "night", "near_limit", "new_device", "new_pin", "pass_through"] as const;
export type FraudRule = (typeof fraudRules)[number];

export type FraudCase = {
  id: number;
  status: "open" | "cleared" | "frozen";
  openedAt: string;
  customer: { id: number; name: string; cif: string };
  decidedBy: PersonRef;
  decidedAt: string | null;
  note: string | null;
  /** Money that waits for this decision. */
  held: number;
  accounts: AccountRef[];
  alerts: {
    id: number;
    rule: FraudRule;
    at: string;
    transfers: { id: number; amount: number; at: string; status: Activity["status"]; to: string; toBank: string | null; posted: boolean }[];
  }[];
};

/** The bank's numbers behind the rules, as text. */
export type FraudNumbers = Record<
  | "large_from" | "many_count" | "many_minutes" | "night_from" | "night_to"
  | "near_from" | "near_count" | "new_minutes" | "pass_from" | "pass_percent" | "pass_minutes",
  string
>;

export type AuditEntry = {
  id: number;
  at: string;
  by: PersonRef;
  action: string;
  /** A closed day has its date as the label and no id. */
  target: { kind: string; id?: number; label?: string; customerId?: number; role?: Role };
  before: Record<string, string | number | null> | null;
  after: Record<string, string | number | null> | null;
};

export type ClearingItem = {
  id: number;
  kind: TransferMethod;
  amount: number;
  fee: number;
  /** "stuck" was sent, but the other bank took too long to answer. */
  status: "waiting" | "sent" | "stuck" | "accepted" | "rejected";
  from: AccountRef;
  to: OtherParty;
  createdAt: string;
  sentAt: string | null;
  answeredAt: string | null;
  askedAt: string | null;
  askedBy: PersonRef | null;
  asking: boolean;
  batch: string | null;
  journalId: number;
  closingJournalId: number | null;
};
export type Clearing = {
  at: string;
  canAct: boolean;
  balance: number;
  explained: number;
  open: ClearingItem[];
  closed: ClearingItem[];
  incoming: { id: number; amount: number; at: string; from: OtherParty; to: AccountRef; journalId: number }[];
  batches: { id: number; reference: string; at: string; items: number; total: number; by: PersonRef }[];
};

export type ProofRun = {
  id: number;
  kind: "load" | "tap";
  startedAt: string;
  finishedAt: string | null;
  succeeded: number;
  refused: number;
  other: number;
  journals: number;
  journalId: number | null;
  seconds: number | null;
  totalBefore: number;
  totalAfter: number;
};
export type Proof = { size: number; retryAt: string | null; load: ProofRun | null; tap: ProofRun | null };

export const bookChecks = [
  "journals_balance", "balances_match_entries", "holds_match", "accounting_equation",
  "accounts_match_control", "clearing_explained", "drawers_match", "interest_explained", "closed_days_match",
] as const;
export type Books = {
  at: string;
  journals: number;
  checks: { key: (typeof bookChecks)[number]; ok: boolean; left: number; right: number; problems: number }[];
};
