import type { Role } from "@/lib/roles";

// What the api functions answer with. Amounts are whole rupiah.

export type PersonRef =
  | { kind: "staff"; id: number; name: string; role: Role }
  | { kind: "customer"; id: number; name: string }
  | { kind: "system" };

export type Product = "savings" | "current";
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

export type RequestKind =
  | "transfer"
  | "cash_deposit"
  | "cash_withdrawal"
  | "reversal"
  | "vault_transfer"
  | "drawer_close";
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
  to: AccountRef | null;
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
  | "reversal";
export const journalKinds = [
  "transfer",
  "cash_deposit",
  "cash_withdrawal",
  "vault_transfer",
  "drawer_close",
  "reversal",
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
  | "transfer_fees" | "account_fees" | "loan_interest" | "cash_overages"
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
  dailyLeft: number;
  accounts: {
    id: number;
    number: string;
    product: Product;
    status: AccountStatus;
    ledger: number;
    held: number;
    available: number;
  }[];
  requests: BankRequest[];
  history: {
    id: number;
    at: string;
    action: "customer.registered" | "account.opened" | "account.status" | "pin.locked";
    by: PersonRef;
    account: string | null;
    after: { status?: AccountStatus; product?: Product; reason?: string } | null;
  }[];
};

export type Activity = {
  id: string;
  slip: string;
  kind: JournalKind;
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
