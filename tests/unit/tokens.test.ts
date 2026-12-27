import { readFileSync } from "node:fs";
import { describe, expect, test } from "vitest";
import { render, tokens } from "../../scripts/tokens.mjs";

type Palette = Record<string, string>;

function luminance(hex: string) {
  const [r, g, b] = [1, 3, 5]
    .map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrast(a: string, b: string) {
  const [high, low] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (high + 0.05) / (low + 0.05);
}

// [foreground, background, minimum WCAG AA ratio]
const pairs: [string, string, number][] = [
  ...["text", "mutedText", "primary", "success", "waiting", "error"].flatMap(
    (name): [string, string, number][] => [
      [name, "background", 4.5],
      [name, "surface", 4.5],
    ],
  ),
  ["onPrimary", "primary", 4.5],
  ["onError", "error", 4.5],
  ["primary", "primarySubtle", 4.5],
  ["success", "successSubtle", 4.5],
  ["waiting", "waitingSubtle", 4.5],
  ["error", "errorSubtle", 4.5],
  ["controlBorder", "background", 3],
  ["controlBorder", "surface", 3],
];

describe.each(["light", "dark"] as const)("%s colors", (mode) => {
  const palette = tokens.color[mode] as Palette;
  test.each(pairs)("%s on %s reaches %d:1", (foreground, background, minimum) => {
    expect(contrast(palette[foreground], palette[background])).toBeGreaterThanOrEqual(minimum);
  });
});

test("both modes define the same colors", () => {
  expect(Object.keys(tokens.color.dark)).toEqual(Object.keys(tokens.color.light));
});

test.each(Object.entries(render()))("%s is up to date with tokens.json", (path, content) => {
  const file = readFileSync(new URL(`../../${path}`, import.meta.url), "utf8");
  expect(file.replaceAll("\r\n", "\n")).toBe(content);
});
