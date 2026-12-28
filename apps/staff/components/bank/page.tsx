"use client";

import { LockKeyhole } from "lucide-react";
import Link from "next/link";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { useMoney } from "@/components/bank/money";
import { useSandbox } from "@/components/sandbox-provider";
import { LoadingRows, StateMessage } from "@/components/states";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { pageRoles, type BankPage } from "@/lib/roles";
import type { Reply } from "@/lib/sandbox";
import { callApi } from "@/lib/supabase-browser";
import { cn } from "@/lib/utils";

export function Page({
  title,
  intro,
  actions,
  children,
}: {
  title: React.ReactNode;
  intro?: React.ReactNode;
  actions?: React.ReactNode;
  children: React.ReactNode;
}) {
  return (
    <div className="grid grid-cols-1 gap-6">
      <div className="flex flex-wrap items-center justify-between gap-x-6 gap-y-3 print:hidden">
        <div className="grid min-w-0 gap-1">
          <h1 className="text-xl font-semibold">{title}</h1>
          {intro ? <p className="max-w-prose text-muted-foreground">{intro}</p> : null}
        </div>
        {actions ? <div className="flex flex-wrap gap-2">{actions}</div> : null}
      </div>
      {children}
    </div>
  );
}

export function Section({
  title,
  action,
  className,
  children,
}: {
  title: string;
  action?: React.ReactNode;
  className?: string;
  children: React.ReactNode;
}) {
  return (
    <section className={cn("grid min-w-0 grid-cols-1 content-start gap-3", className)}>
      <div className="flex min-h-9 flex-wrap items-center justify-between gap-2">
        <h2 className="text-base font-semibold">{title}</h2>
        {action ? <div className="ml-auto">{action}</div> : null}
      </div>
      {children}
    </section>
  );
}

export function Panel({ className, children }: { className?: string; children: React.ReactNode }) {
  return <div className={cn("rounded-md border bg-surface", className)}>{children}</div>;
}

/** Names and values. Empty values are left out. */
export function Details({ rows }: { rows: [string, React.ReactNode][] }) {
  return (
    <dl className="grid grid-cols-[auto_minmax(0,1fr)] gap-x-6 gap-y-2">
      {rows.map(([name, value]) =>
        value === null || value === undefined || value === "" ? null : (
          <div key={name} className="contents">
            <dt className="text-muted-foreground">{name}</dt>
            <dd className="min-w-0 text-right wrap-break-word">{value}</dd>
          </div>
        ),
      )}
    </dl>
  );
}

type Query<T> = {
  data: Reply<T> | undefined;
  isError: boolean;
  fetchStatus: string;
  refetch: () => unknown;
};

/** Shows an answer, or why there is none: loading, offline, failed, or not for this role. */
export function Loaded<T>({
  query,
  page,
  rows,
  children,
}: {
  query: Query<T>;
  page: BankPage;
  rows?: number;
  children: (data: T) => React.ReactNode;
}) {
  const t = useTranslations("States");
  const { data } = query;
  if (data?.code === "ok") return children(data as T);
  if (data?.code === "not_allowed") return <WrongRole page={page} />;
  if (data?.code === "not_found") {
    return <StateMessage kind="empty" title={t("notFoundTitle")} body={t("notFoundBody")} />;
  }
  if (!data && query.fetchStatus === "paused") {
    return <StateMessage kind="offline" title={t("offlineTitle")} body={t("offlineBody")} />;
  }
  if (data || query.isError) {
    return (
      <StateMessage
        kind="error"
        title={t("errorTitle")}
        body={t("errorBody")}
        action={
          <Button variant="outline" onClick={() => void query.refetch()}>
            {t("retry")}
          </Button>
        }
      />
    );
  }
  return <LoadingRows rows={rows} />;
}

/** Changes who the visitor is. */
export function useChoosePerson() {
  const { sandbox, refresh } = useSandbox();
  const [pending, setPending] = useState(false);
  const staff = sandbox?.code === "ok" ? sandbox.staff : [];
  async function choose(id: number) {
    setPending(true);
    await callApi("choose_person", { p_kind: "staff", p_id: id });
    await refresh();
    setPending(false);
  }
  return { staff, choose, pending };
}

/** One visitor plays every role, so a refusal offers the roles that may. */
export function WrongRole({ page }: { page: BankPage }) {
  const t = useTranslations("States");
  const roles = useTranslations("Roles");
  const { staff, choose, pending } = useChoosePerson();
  const allowed = staff.filter((member) => (pageRoles[page] as readonly string[]).includes(member.role));
  return (
    <div className="flex items-start gap-3 rounded-md border bg-surface p-4">
      <LockKeyhole aria-hidden className="mt-0.5 size-5 shrink-0 text-muted-foreground" />
      <div className="grid gap-1">
        <p className="font-semibold">{t("wrongRoleTitle")}</p>
        <p className="max-w-prose text-muted-foreground">{t("wrongRoleBody")}</p>
        <div className="mt-2 flex flex-wrap gap-2">
          {allowed.slice(0, 3).map((member) => (
            <Button key={member.id} variant="outline" disabled={pending} onClick={() => void choose(member.id)}>
              {t("switchTo", { role: roles(member.role) })}
            </Button>
          ))}
        </div>
      </div>
    </div>
  );
}

export function MoreButton({ query }: { query: { hasNextPage: boolean; isFetchingNextPage: boolean; fetchNextPage: () => unknown } }) {
  const t = useTranslations("States");
  if (!query.hasNextPage) return null;
  return (
    <div className="border-t p-3 text-center">
      <Button variant="ghost" disabled={query.isFetchingNextPage} onClick={() => void query.fetchNextPage()}>
        {query.isFetchingNextPage ? t("loading") : t("more")}
      </Button>
    </div>
  );
}

/** A label, its field, and one line below it for help or an error. */
export function Field({
  id,
  label,
  hint,
  error,
  children,
}: {
  id: string;
  label: string;
  hint?: React.ReactNode;
  error?: string | null;
  children: React.ReactNode;
}) {
  return (
    <div className="grid content-start gap-1">
      <label htmlFor={id}>{label}</label>
      {children}
      <p id={`${id}-hint`} className={cn("min-h-4 text-xs", error ? "text-destructive" : "text-muted-foreground")}>
        {error ?? hint}
      </p>
    </div>
  );
}

/** One line of explanation that is recorded, and the button it unlocks. */
export function ReasonForm({
  id,
  label,
  hint,
  submit,
  cancel,
  destructive = false,
  onSubmit,
  onCancel,
}: {
  id: string;
  label: string;
  hint: string;
  submit: string;
  cancel: string;
  destructive?: boolean;
  onSubmit: (reason: string) => Promise<void>;
  onCancel: () => void;
}) {
  const { busy } = useMoney();
  const [reason, setReason] = useState("");
  return (
    <form
      className="grid gap-3"
      onSubmit={(event) => {
        event.preventDefault();
        void onSubmit(reason);
      }}
    >
      <Field id={id} label={label} hint={hint}>
        <Input
          id={id}
          aria-describedby={`${id}-hint`}
          autoFocus
          required
          maxLength={200}
          value={reason}
          onChange={(event) => setReason(event.target.value)}
        />
      </Field>
      <div className="flex flex-wrap gap-2">
        <Button type="submit" variant={destructive ? "destructive" : "default"} disabled={busy || reason.trim() === ""}>
          {submit}
        </Button>
        <Button variant="outline" disabled={busy} onClick={onCancel}>
          {cancel}
        </Button>
      </div>
    </form>
  );
}

/** Two or three views of one page. The first has no parameter in its address. */
export function Tabs({ label, tabs, current }: { label: string; tabs: { href: string; name: string }[]; current: string }) {
  return (
    <nav aria-label={label} className="flex flex-wrap gap-x-2 border-b">
      {tabs.map(({ href, name }) => (
        <Link
          key={href}
          href={href}
          aria-current={href === current ? "page" : undefined}
          className="flex min-h-11 items-center border-b-2 border-transparent px-3 text-muted-foreground aria-[current=page]:border-primary aria-[current=page]:font-semibold aria-[current=page]:text-primary lg:min-h-9"
        >
          {name}
        </Link>
      ))}
    </nav>
  );
}

export const selectStyle =
  "h-9 w-full rounded-md border border-input bg-surface px-3 max-md:h-11 max-md:text-base pointer-coarse:h-11";
