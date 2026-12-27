import { existsSync, readFileSync } from "node:fs";
import { describe, expect, test } from "vitest";

const languages = ["id", "en", "zh"] as const;
const root = new URL("../../", import.meta.url);

function read(path: string) {
  return JSON.parse(readFileSync(new URL(path, root), "utf8"));
}

/** { Slip: { debit: "x" } } becomes { "Slip.debit": "x" }. */
function flatten(value: object, prefix = ""): Record<string, string> {
  return Object.entries(value).reduce<Record<string, string>>((all, [key, item]) => {
    const name = prefix ? `${prefix}.${key}` : key;
    return typeof item === "string"
      ? { ...all, [name]: item }
      : { ...all, ...flatten(item, name) };
  }, {});
}

/** The names used in a text, once each. Plural forms repeat them: {count, plural, one{…}}. */
const placeholders = (text: string) =>
  [...new Set(Array.from(text.matchAll(/\{([a-z]\w*)[,}]/gi), (match) => match[1]))].sort();

const apps = {
  staff: (language: string) => flatten(read(`apps/staff/messages/${language}.json`)),
  mobile: (language: string) =>
    Object.fromEntries(
      Object.entries(read(`apps/mobile/lib/l10n/app_${language}.arb`)).filter(
        ([key]) => !key.startsWith("@"),
      ),
    ) as Record<string, string>,
};

describe.each(Object.entries(apps))("%s translations", (_, load) => {
  const indonesian = load("id");

  test.each(languages)("%s has the same keys as Indonesian", (language) => {
    expect(Object.keys(load(language)).sort()).toEqual(Object.keys(indonesian).sort());
  });

  test.each(languages)("%s has no empty text and the same placeholders", (language) => {
    for (const [key, text] of Object.entries(load(language))) {
      expect(text.trim(), key).not.toBe("");
      expect(placeholders(text), key).toEqual(placeholders(indonesian[key]));
    }
  });
});

test("both apps have translation files", () => {
  expect(existsSync(new URL("apps/staff/messages/id.json", root))).toBe(true);
  expect(existsSync(new URL("apps/mobile/lib/l10n/app_id.arb", root))).toBe(true);
});
