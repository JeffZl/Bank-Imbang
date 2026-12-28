"use client";

import {
  ArrowLeftRight,
  BadgeCheck,
  Banknote,
  BookOpenText,
  ClipboardCheck,
  Ellipsis,
  HandCoins,
  ListTodo,
  ScrollText,
  Settings2,
  ShieldAlert,
  Users,
  Vault,
} from "lucide-react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { useTranslations } from "next-intl";
import { useSandbox } from "@/components/sandbox-provider";
import { canOpen } from "@/lib/roles";
import { cn } from "@/lib/utils";

/** Every staff page. Pages appear in the menu once they are ready. */
export const navigation = [
  { key: "tasks", href: "/tasks", icon: ListTodo, group: "work", ready: true },
  { key: "customers", href: "/customers", icon: Users, group: "work", ready: true },
  { key: "approvals", href: "/approvals", icon: ClipboardCheck, group: "work", ready: true },
  { key: "counter", href: "/counter", icon: Banknote, group: "work", ready: true },
  { key: "cash", href: "/cash", icon: Vault, group: "work", ready: true },
  { key: "fraud", href: "/fraud", icon: ShieldAlert, group: "work", ready: false },
  { key: "loans", href: "/loans", icon: HandCoins, group: "work", ready: false },
  { key: "ledger", href: "/ledger", icon: BookOpenText, group: "books", ready: true },
  { key: "clearing", href: "/clearing", icon: ArrowLeftRight, group: "books", ready: false },
  { key: "proof", href: "/proof", icon: BadgeCheck, group: "books", ready: false },
  { key: "audit", href: "/audit", icon: ScrollText, group: "books", ready: false },
  { key: "operations", href: "/operations", icon: Settings2, group: "books", ready: false },
] as const;

const more = { key: "more", href: "/more", icon: Ellipsis } as const;
const groups = ["work", "books"] as const;

function useIsActive() {
  const pathname = usePathname();
  return (href: string) => pathname === href || pathname.startsWith(`${href}/`);
}

/** The finished pages this person's role works with. */
export function usePages() {
  const { sandbox } = useSandbox();
  const role = sandbox?.code === "ok" && sandbox.person?.kind === "staff" ? sandbox.person.role : null;
  return navigation.filter((item) => item.ready && (!role || canOpen(item.key, role)));
}

/** Phone: four tabs along the bottom. */
export function BottomBar({ className }: { className?: string }) {
  const t = useTranslations("Navigation");
  const isActive = useIsActive();
  return (
    <nav
      aria-label={t("label")}
      className={cn("grid grid-cols-4 border-t bg-surface pb-[env(safe-area-inset-bottom)]", className)}
    >
      {[...navigation.slice(0, 3), more].map(({ key, href, icon: Icon }) => (
        <Link
          key={key}
          href={href}
          aria-current={isActive(href) ? "page" : undefined}
          className="flex min-h-14 min-w-0 flex-col items-center justify-center gap-1 px-1 text-xs text-muted-foreground -outline-offset-2 aria-[current=page]:font-semibold aria-[current=page]:text-primary"
        >
          <Icon className="size-5 shrink-0" aria-hidden />
          <span className="max-w-full truncate">{t(key)}</span>
        </Link>
      ))}
    </nav>
  );
}

/**
 * Tablet: icons with a label below. Desktop: a full list in groups.
 * `showAll` is for the preview page, which shows the finished menu.
 */
export function Sidebar({ showAll = false, className }: { showAll?: boolean; className?: string }) {
  const t = useTranslations("Navigation");
  const isActive = useIsActive();
  const pages = usePages();
  const items = showAll ? navigation : pages;
  const link =
    "flex min-h-11 items-center gap-1 rounded-md text-muted-foreground transition-colors hover:bg-primary-subtle aria-[current=page]:bg-primary-subtle aria-[current=page]:font-semibold aria-[current=page]:text-primary max-lg:flex-col max-lg:justify-center max-lg:px-1 max-lg:py-2 max-lg:text-xs lg:min-h-9 lg:gap-3 lg:px-3 pointer-coarse:min-h-11";
  return (
    <nav aria-label={t("label")} className={cn("grid content-start gap-4 p-2 lg:p-3", className)}>
      {groups.map((group) => {
        const entries = items.filter((item) => item.group === group);
        if (entries.length === 0) return null;
        return (
          <div key={group} className="grid gap-1">
            <p className="px-3 pb-1 text-xs text-muted-foreground max-lg:hidden">{t(group)}</p>
            {entries.map(({ key, href, icon: Icon }) => (
              <Link
                key={key}
                href={href}
                aria-current={isActive(href) ? "page" : undefined}
                className={link}
              >
                <Icon className="size-5 shrink-0 lg:size-4" aria-hidden />
                <span className="max-w-full truncate">{t(key)}</span>
              </Link>
            ))}
          </div>
        );
      })}
      <Link
        href={more.href}
        aria-current={isActive(more.href) ? "page" : undefined}
        className={cn(link, "lg:hidden")}
      >
        <more.icon className="size-5 shrink-0" aria-hidden />
        <span className="max-w-full truncate">{t("more")}</span>
      </Link>
    </nav>
  );
}
