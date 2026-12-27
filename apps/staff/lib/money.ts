/** Whole rupiah. The API sends amounts as strings so no digit is ever lost. */
export type Rupiah = bigint;

/** 50000000n becomes "50.000.000", the same in every language. */
export function formatDigits(amount: Rupiah): string {
  const digits = (amount < 0n ? -amount : amount).toString();
  return (amount < 0n ? "-" : "") + digits.replace(/\B(?=(\d{3})+$)/g, ".");
}

/** 1250000n becomes "Rp1.250.000". */
export function formatRupiah(amount: Rupiah): string {
  return amount < 0n ? `-Rp${formatDigits(-amount)}` : `Rp${formatDigits(amount)}`;
}
