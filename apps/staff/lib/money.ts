/** Whole rupiah. A number from the API is exact up to nine quadrillion. */
export type Rupiah = bigint | number;

/** 50000000 becomes "50.000.000", the same in every language. */
export function formatDigits(amount: Rupiah): string {
  const whole = BigInt(amount); // Refuses anything that is not a whole number.
  const digits = (whole < 0n ? -whole : whole).toString();
  return (whole < 0n ? "-" : "") + digits.replace(/\B(?=(\d{3})+$)/g, ".");
}

/** 1250000 becomes "Rp1.250.000". */
export function formatRupiah(amount: Rupiah): string {
  const digits = formatDigits(amount);
  return digits.startsWith("-") ? `-Rp${digits.slice(1)}` : `Rp${digits}`;
}
