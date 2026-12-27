import { describe, expect, test } from "vitest";
import { negotiateLocale } from "../../apps/staff/i18n/config";
import { formatDigits, formatRupiah } from "../../apps/staff/lib/money";

describe("rupiah", () => {
  test.each([
    [0n, "Rp0"],
    [999n, "Rp999"],
    [1_000n, "Rp1.000"],
    [1_250_000n, "Rp1.250.000"],
    [9_007_199_254_740_993n, "Rp9.007.199.254.740.993"],
    [-2_500n, "-Rp2.500"],
  ])("%s is written %s", (amount, text) => {
    expect(formatRupiah(amount)).toBe(text);
  });

  test("digits have no currency sign", () => {
    expect(formatDigits(50_000_000n)).toBe("50.000.000");
  });
});

describe("first-visit language", () => {
  test.each([
    [null, "id"],
    ["fr-FR,fr;q=0.9", "id"],
    ["en-US,en;q=0.9,id;q=0.8", "en"],
    ["fr;q=0.9,zh-CN;q=0.8,en;q=0.5", "zh"],
    ["en;q=0.3,id;q=0.9", "id"],
    ["in-ID", "id"],
    ["en;q=0,zh", "zh"],
  ])("%s gives %s", (header, locale) => {
    expect(negotiateLocale(header)).toBe(locale);
  });
});
