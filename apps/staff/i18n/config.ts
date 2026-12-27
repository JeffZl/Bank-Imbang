export const locales = ["id", "en", "zh"] as const;
export type Locale = (typeof locales)[number];
export const defaultLocale: Locale = "id";
export const localeCookie = "locale";

/** Value for the html lang attribute. */
export const htmlLang: Record<Locale, string> = { id: "id", en: "en", zh: "zh-Hans" };

export const themes = ["system", "light", "dark"] as const;
export type Theme = (typeof themes)[number];
export const themeCookie = "theme";

export function isLocale(value: unknown): value is Locale {
  return locales.includes(value as Locale);
}

export function isTheme(value: unknown): value is Theme {
  return themes.includes(value as Theme);
}

/** Picks the first supported language from an Accept-Language header. */
export function negotiateLocale(header: string | null): Locale {
  const preferred = (header ?? "")
    .split(",")
    .map((part) => {
      const [tag, ...params] = part.trim().split(";");
      const quality = params.find((p) => p.trim().startsWith("q="));
      return { tag: tag.toLowerCase(), q: quality ? Number(quality.trim().slice(2)) : 1 };
    })
    .filter(({ tag, q }) => tag && q > 0)
    .sort((a, b) => b.q - a.q);
  for (const { tag } of preferred) {
    // "in" is the old code for Indonesian that some Android browsers still send.
    const language = tag.split("-")[0] === "in" ? "id" : tag.split("-")[0];
    if (isLocale(language)) return language;
  }
  return defaultLocale;
}
