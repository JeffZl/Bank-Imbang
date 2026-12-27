"use client";

import { Check } from "lucide-react";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { useSandbox } from "@/components/sandbox-provider";
import type { StaffMember } from "@/lib/sandbox";
import { callApi } from "@/lib/supabase-browser";

/** The staff roles a visitor can be. */
export function PersonList({ staff, selected }: { staff: StaffMember[]; selected?: number }) {
  const t = useTranslations("Sandbox");
  const role = useTranslations("Roles");
  const tasks = useTranslations("RoleTasks");
  const { refresh } = useSandbox();
  const [pending, setPending] = useState<number | null>(null);
  const [failed, setFailed] = useState(false);

  async function choose(id: number) {
    setPending(id);
    setFailed(false);
    const { code } = await callApi("choose_person", { p_kind: "staff", p_id: id });
    if (code === "failed") setFailed(true);
    else await refresh();
    setPending(null);
  }

  return (
    <div className="grid gap-2">
      <ul className="overflow-hidden rounded-md border bg-surface">
        {staff.map((member) => {
          const isSelected = member.id === selected;
          return (
            <li key={member.id} className="border-b last:border-b-0">
              <button
                type="button"
                aria-pressed={isSelected}
                disabled={pending !== null}
                onClick={() => void choose(member.id)}
                className="flex min-h-14 w-full items-center justify-between gap-4 px-4 py-2 text-left -outline-offset-2 transition-colors hover:bg-primary-subtle disabled:opacity-55 aria-pressed:bg-primary-subtle"
              >
                <span className="grid min-w-0">
                  <span className="font-semibold">{role(member.role)}</span>
                  <span className="text-xs text-muted-foreground">{tasks(member.role)}</span>
                </span>
                <span className="flex shrink-0 items-center gap-2 text-xs text-muted-foreground">
                  {member.name}
                  {isSelected ? (
                    <Check className="size-4 text-primary" role="img" aria-label={t("current")} />
                  ) : null}
                </span>
              </button>
            </li>
          );
        })}
      </ul>
      <p role="status" className="text-destructive">
        {failed ? t("failed") : null}
      </p>
    </div>
  );
}
