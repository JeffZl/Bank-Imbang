"use client";

import { useLocale, useTranslations } from "next-intl";
import { useId, useTransition } from "react";
import { saveLocale, saveTheme } from "@/i18n/actions";
import { locales, themes, type Theme } from "@/i18n/config";
import { cn } from "@/lib/utils";

// Each language is named in itself, so people can find their own.
const languageNames = { id: "Bahasa Indonesia", en: "English", zh: "简体中文" } as const;

const selectClass =
  "h-9 w-full rounded-md border border-input bg-surface px-2 text-sm disabled:opacity-60 max-md:h-11 pointer-coarse:h-11";

export function Preferences({ theme, className }: { theme: Theme; className?: string }) {
  const t = useTranslations("Preferences");
  const locale = useLocale();
  const id = useId();
  const [pending, startTransition] = useTransition();
  return (
    <div className={cn("grid gap-3", className)}>
      <div className="grid gap-1">
        <label htmlFor={`${id}-locale`} className="text-xs text-muted-foreground">
          {t("language")}
        </label>
        <select
          id={`${id}-locale`}
          className={selectClass}
          value={locale}
          disabled={pending}
          onChange={(e) => startTransition(() => saveLocale(e.target.value))}
        >
          {locales.map((code) => (
            <option key={code} value={code}>
              {languageNames[code]}
            </option>
          ))}
        </select>
      </div>
      <div className="grid gap-1">
        <label htmlFor={`${id}-theme`} className="text-xs text-muted-foreground">
          {t("theme")}
        </label>
        <select
          id={`${id}-theme`}
          className={selectClass}
          value={theme}
          disabled={pending}
          onChange={(e) => startTransition(() => saveTheme(e.target.value))}
        >
          {themes.map((name) => (
            <option key={name} value={name}>
              {t(name)}
            </option>
          ))}
        </select>
      </div>
    </div>
  );
}
