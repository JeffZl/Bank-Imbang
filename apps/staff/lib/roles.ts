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
