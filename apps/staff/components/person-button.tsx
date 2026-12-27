"use client";

import { UserRoundCog } from "lucide-react";
import Link from "next/link";
import { useTranslations } from "next-intl";
import { useSandbox } from "@/components/sandbox-provider";

/** Shows who the visitor is now, and leads to the page where they can switch. */
export function PersonButton() {
  const t = useTranslations("Sandbox");
  const role = useTranslations("Roles");
  const { sandbox } = useSandbox();
  if (sandbox?.code !== "ok" || sandbox.person?.kind !== "staff") return null;
  return (
    <Link
      href="/sandbox"
      className="ml-auto flex min-h-11 min-w-0 items-center gap-2 rounded-md px-2 text-primary hover:bg-primary-subtle"
    >
      <UserRoundCog className="size-4 shrink-0" aria-hidden />
      <span className="truncate font-semibold">{role(sandbox.person.role)}</span>
      <span className="sr-only">. {t("change")}</span>
    </Link>
  );
}
