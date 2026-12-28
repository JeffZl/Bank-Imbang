export const roles = [
  "customer_service",
  "teller",
  "supervisor",
  "fraud_officer",
  "loan_officer",
  "finance",
  "operations",
  "auditor",
] as const;
export type Role = (typeof roles)[number];

/**
 * Which roles a page is for. The menu follows this, but the database decides:
 * every function checks the role again.
 */
export const pageRoles = {
  customers: ["customer_service", "teller", "supervisor", "fraud_officer", "loan_officer", "auditor"],
  approvals: ["supervisor", "teller", "customer_service", "fraud_officer", "loan_officer", "finance", "auditor"],
  counter: ["teller"],
  cash: ["teller", "supervisor", "auditor"],
  ledger: ["finance", "auditor"],
  journal: ["finance", "teller", "supervisor", "customer_service", "fraud_officer", "loan_officer", "operations", "auditor"],
  fraud: ["fraud_officer", "supervisor", "auditor"],
  loans: ["loan_officer", "supervisor", "auditor"],
  clearing: ["operations", "finance", "supervisor", "auditor"],
  operations: ["operations", "auditor"],
  proof: roles,
  audit: ["auditor"],
  register: ["customer_service"],
} as const satisfies Record<string, readonly Role[]>;
export type BankPage = keyof typeof pageRoles;

export const canOpen = (page: string, role: Role) =>
  !(page in pageRoles) || (pageRoles[page as BankPage] as readonly Role[]).includes(role);
