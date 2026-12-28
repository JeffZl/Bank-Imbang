"use client";

import Link from "next/link";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { Field, Loaded, MoreButton, Page, Panel, selectStyle } from "@/components/bank/page";
import { useCodeText, useDates, usePersonText } from "@/components/bank/text";
import { useBankPages } from "@/components/bank/use-bank";
import { useSandbox } from "@/components/sandbox-provider";
import { StateMessage } from "@/components/states";
import { Input } from "@/components/ui/input";
import type { AuditEntry } from "@/lib/bank";
import { formatRupiah } from "@/lib/money";

/** The first word of an action, and "view" for who looked at whom. */
const kinds = ["view", "request", "journal", "account", "alert", "case", "customer", "pin", "device", "transfer", "batch", "schedules", "loan", "card", "limit", "day", "proof", "session"] as const;

export function AuditPage() {
  const t = useTranslations("Audit");
  const nav = useTranslations("Navigation");
  const { sandbox } = useSandbox();
  const staff = sandbox?.code === "ok" ? sandbox.staff : [];
  const [kind, setKind] = useState("");
  const [person, setPerson] = useState("");
  const [date, setDate] = useState("");
  const query = useBankPages<AuditEntry>(
    "audit_log",
    { p_kind: kind || null, p_staff: person ? Number(person) : null, p_date: date || null },
    (next) => ({ p_before: next }),
  );
  const rows = query.data?.pages.flatMap((page) => ("items" in page ? page.items : [])) ?? [];
  return (
    <Page title={nav("audit")} intro={t("intro")}>
      <Loaded query={{ ...query, data: query.data?.pages[0] }} page="audit" rows={8}>
        {() => (
          <div className="grid max-w-4xl grid-cols-1 gap-4">
            <div className="grid gap-x-4 sm:grid-cols-3">
              <Field id="kind" label={t("kind")}>
                <select id="kind" className={selectStyle} value={kind} onChange={(event) => setKind(event.target.value)}>
                  <option value="">{t("allKinds")}</option>
                  {kinds.map((option) => (
                    <option key={option} value={option}>
                      {t(`kind_${option}`)}
                    </option>
                  ))}
                </select>
              </Field>
              <Field id="person" label={t("person")}>
                <select id="person" className={selectStyle} value={person} onChange={(event) => setPerson(event.target.value)}>
                  <option value="">{t("everyone")}</option>
                  {staff.map((member) => (
                    <option key={member.id} value={member.id}>
                      {member.name}
                    </option>
                  ))}
                </select>
              </Field>
              <Field id="date" label={t("date")}>
                <Input id="date" type="date" value={date} onChange={(event) => setDate(event.target.value)} />
              </Field>
            </div>
            {rows.length === 0 ? (
              <StateMessage kind="empty" title={t("noneTitle")} body={t("noneBody")} />
            ) : (
              <Panel className="overflow-hidden">
                <ol>
                  {rows.map((entry) => (
                    <Entry key={entry.id} entry={entry} />
                  ))}
                </ol>
                <MoreButton query={query} />
              </Panel>
            )}
          </div>
        )}
      </Loaded>
    </Page>
  );
}

function Entry({ entry }: { entry: AuditEntry }) {
  const t = useTranslations("Audit");
  const roles = useTranslations("Roles");
  const dates = useDates();
  const personText = usePersonText();
  const changes = useChanges(entry);
  const { target } = entry;
  const href = target.customerId
    ? target.kind === "case"
      ? `/fraud?id=${target.id}`
      : `/customers/${target.customerId}`
    : target.kind === "journal"
      ? `/journals/${target.id}`
      : null;
  const label =
    target.kind === "day" && target.label
      ? dates.date(target.label)
      : target.role && target.label
        ? `${target.label}, ${roles(target.role)}`
        : target.label;
  return (
    <li className="grid gap-x-6 gap-y-1 border-b px-4 py-3 last:border-b-0 md:grid-cols-[11rem_minmax(0,1fr)]">
      <p className="text-xs text-muted-foreground md:pt-0.5">
        {dates.dateTime(entry.at)}
        <br />
        {personText(entry.by)}
      </p>
      <div className="grid min-w-0 gap-1">
        <p className="font-semibold">{t(`actions.${entry.action}` as "actions.pin.changed")}</p>
        {label ? (
          href ? (
            <Link href={href} className="w-fit text-primary underline underline-offset-4 max-md:inline-flex max-md:min-h-11 max-md:items-center">
              {label}
            </Link>
          ) : (
            <p>{label}</p>
          )
        ) : null}
        {changes.length > 0 ? (
          <dl className="flex flex-wrap gap-x-6 gap-y-1 text-muted-foreground">
            {changes.map(({ name, before, after }) => (
              <div key={name} className="flex min-w-0 flex-wrap gap-x-2">
                <dt>{name}</dt>
                <dd className="min-w-0 text-foreground wrap-break-word">{before ? t("change", { before, after }) : after}</dd>
              </div>
            ))}
          </dl>
        ) : null}
      </div>
    </li>
  );
}

/** What an entry changed, translated where it is a known word. */
function useChanges({ before, after }: AuditEntry) {
  const t = useTranslations("Audit");
  const words = useTranslations("AuditWords");
  const codeText = useCodeText();
  const codes = useTranslations("Codes");
  const show = (key: string, value: string | number) => {
    if (key === "amount" || key === "each" || key === "daily") return formatRupiah(Number(value));
    const text = String(value);
    if (key === "reason") return codes.has(text as "failed") ? codeText(text) : text;
    return words.has(text as "active") ? words(text as "active") : text;
  };
  return (["status", "product", "kind", "rule", "amount", "each", "daily", "months", "items", "succeeded", "refused", "until", "reason"] as const).flatMap((key) => {
    const value = after?.[key];
    // A limit that was turned off.
    if (key === "daily" && value === null) return [{ name: t("field_daily"), before: null, after: t("limitOff") }];
    if (value === undefined || value === null || value === "") return [];
    const old = before?.[key];
    return [{ name: t(`field_${key}`), before: old == null ? null : show(key, old), after: show(key, value) }];
  });
}
