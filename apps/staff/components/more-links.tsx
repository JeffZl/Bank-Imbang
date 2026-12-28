"use client";

import { ChevronRight } from "lucide-react";
import Link from "next/link";
import { useTranslations } from "next-intl";
import { navigation, usePages } from "@/components/navigation";

/** The pages that do not fit in the phone's bottom bar. */
export function MoreLinks() {
  const t = useTranslations("Navigation");
  const inBar: string[] = navigation.slice(0, 3).map((item) => item.key);
  const pages = usePages().filter((item) => !inBar.includes(item.key));
  if (pages.length === 0) return null;
  return (
    <ul className="overflow-hidden rounded-md border bg-surface">
      {pages.map(({ key, href, icon: Icon }) => (
        <li key={key} className="border-b last:border-b-0">
          <Link
            href={href}
            className="flex min-h-14 items-center gap-3 px-4 -outline-offset-2 transition-colors hover:bg-primary-subtle"
          >
            <Icon aria-hidden className="size-5 text-primary" />
            <span className="grow font-semibold">{t(key)}</span>
            <ChevronRight aria-hidden className="size-4 text-muted-foreground" />
          </Link>
        </li>
      ))}
    </ul>
  );
}
