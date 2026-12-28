"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useTranslations } from "next-intl";
import { useDeferredValue, useState } from "react";
import { Field, Loaded, MoreButton, Page, Panel } from "@/components/bank/page";
import { Money, useDates } from "@/components/bank/text";
import { useBank, useBankPages } from "@/components/bank/use-bank";
import { StateMessage } from "@/components/states";
import { StatusLabel } from "@/components/status-label";
import { Input } from "@/components/ui/input";
import { Table, TableBody, TableCell, TableFooter, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { journalKinds, type JournalKind, type JournalRow, type LedgerEntries, type TrialBalance } from "@/lib/bank";
import { formatDigits } from "@/lib/money";
import { cn } from "@/lib/utils";

const selectStyle =
  "h-9 w-full rounded-md border border-input bg-surface px-3 max-md:h-11 max-md:text-base pointer-coarse:h-11";

function LedgerPage({ children }: { children: React.ReactNode }) {
  const t = useTranslations("Ledger");
  const nav = useTranslations("Navigation");
  const path = usePathname();
  const tab = (href: string, name: string) => (
    <Link
      href={href}
      aria-current={path === href ? "page" : undefined}
      className="flex min-h-11 items-center border-b-2 border-transparent px-3 text-muted-foreground aria-[current=page]:border-primary aria-[current=page]:font-semibold aria-[current=page]:text-primary lg:min-h-9"
    >
      {name}
    </Link>
  );
  return (
    <Page title={nav("ledger")}>
      <nav aria-label={nav("ledger")} className="-mb-2 flex gap-2 border-b">
        {tab("/ledger", t("trialBalance"))}
        {tab("/ledger/journals", t("journals"))}
      </nav>
      {children}
    </Page>
  );
}

const types = ["asset", "liability", "equity", "income", "expense"] as const;

export function TrialBalancePage() {
  const t = useTranslations("Ledger");
  const gl = useTranslations("Gl");
  const [date, setDate] = useState("");
  const query = useBank<TrialBalance>("trial_balance", { p_date: date || null }, { keep: true });
  return (
    <LedgerPage>
      <Loaded query={query} page="ledger" rows={8}>
        {(trial) => {
          const balanced = trial.totalDebit === trial.totalCredit;
          return (
            <div className="grid max-w-4xl grid-cols-1 gap-4">
              <div className="max-w-60">
                <Field id="date" label={t("asOf")}>
                  <Input
                    id="date"
                    type="date"
                    min={trial.firstDate}
                    max={trial.lastDate}
                    value={date || trial.date}
                    onChange={(event) => setDate(event.target.value)}
                  />
                </Field>
              </div>
              <Panel className="overflow-hidden">
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead className="pl-4 max-sm:pr-0 max-sm:pl-3">{t("account")}</TableHead>
                      <TableHead className="text-right">{t("debit")}</TableHead>
                      <TableHead className="pr-4 text-right max-sm:pr-3">{t("credit")}</TableHead>
                    </TableRow>
                  </TableHeader>
                  {types.map((type) => (
                    <TableBody key={type} className="border-b">
                      <TableRow className="hover:bg-transparent">
                        <th colSpan={3} scope="rowgroup" className="px-4 pt-4 pb-1 text-left max-sm:px-3 text-xs font-normal text-muted-foreground">
                          {t(type)}
                        </th>
                      </TableRow>
                      {trial.accounts
                        .filter((account) => account.type === type)
                        .map((account) => (
                          <TableRow key={account.code}>
                            <TableCell className="pl-4 whitespace-normal max-sm:pr-0 max-sm:pl-3">
                              <Link href={`/ledger/accounts/${account.code}`} className="underline-offset-4 hover:underline max-md:flex max-md:min-h-11 max-md:items-center">
                                <span>
                                  {gl(account.key)}
                                  <span className="block text-xs text-muted-foreground tabular-nums">{account.code}</span>
                                </span>
                              </Link>
                            </TableCell>
                            <Side value={account.debit} />
                            <Side value={account.credit} className="pr-4 max-sm:pr-3" />
                          </TableRow>
                        ))}
                    </TableBody>
                  ))}
                  <TableFooter>
                    <TableRow className="hover:bg-transparent">
                      <TableCell className="pl-4 font-semibold max-sm:pr-0 max-sm:pl-3">{t("total")}</TableCell>
                      <TableCell className="money text-right font-semibold max-sm:px-1 max-sm:text-xs">{formatDigits(trial.totalDebit)}</TableCell>
                      <TableCell className="money pr-4 text-right font-semibold max-sm:pr-3 max-sm:pl-1 max-sm:text-xs">{formatDigits(trial.totalCredit)}</TableCell>
                    </TableRow>
                  </TableFooter>
                </Table>
              </Panel>
              <p className={balanced ? "text-success" : "font-semibold text-destructive"}>
                {t(balanced ? "balanced" : "unbalanced")}
              </p>
            </div>
          );
        }}
      </Loaded>
    </LedgerPage>
  );
}

function Side({ value, className }: { value: number; className?: string }) {
  return (
    <TableCell className={cn("money text-right max-sm:px-1 max-sm:text-xs", value === 0 && "text-muted-foreground", className)}>
      {value === 0 ? "–" : formatDigits(value)}
    </TableCell>
  );
}

export function JournalsPage() {
  const t = useTranslations("Ledger");
  const kinds = useTranslations("JournalKinds");
  const dates = useDates();
  const [text, setText] = useState("");
  const [kind, setKind] = useState<JournalKind | "">("");
  const [date, setDate] = useState("");
  const search = useDeferredValue(text.trim());
  const query = useBankPages<JournalRow>(
    "journals",
    { p_search: search, p_kind: kind || null, p_date: date || null },
    (next) => ({ p_before: next }),
  );
  const rows = query.data?.pages.flatMap((page) => ("items" in page ? page.items : [])) ?? [];
  return (
    <LedgerPage>
      <Loaded query={{ ...query, data: query.data?.pages[0] }} page="ledger" rows={8}>
        {() => (
          <div className="grid grid-cols-1 gap-4">
            <div className="grid gap-x-4 sm:grid-cols-3">
              <Field id="search" label={t("reference")}>
                <Input id="search" type="search" placeholder="TRF-" autoComplete="off" value={text} onChange={(event) => setText(event.target.value)} />
              </Field>
              <Field id="kind" label={t("kind")}>
                <select id="kind" className={selectStyle} value={kind} onChange={(event) => setKind(event.target.value as JournalKind | "")}>
                  <option value="">{t("allKinds")}</option>
                  {journalKinds.map((option) => (
                    <option key={option} value={option}>
                      {kinds(option)}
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
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead className="pl-4">{t("reference")}</TableHead>
                      <TableHead className="max-lg:hidden">{t("kind")}</TableHead>
                      <TableHead className="max-md:hidden">{t("party")}</TableHead>
                      <TableHead className="text-right max-md:pr-4">{t("amount")}</TableHead>
                      <TableHead className="pr-4 max-md:hidden">{t("status")}</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {rows.map((row) => (
                      <TableRow key={row.id}>
                        <TableCell className="pl-4 tabular-nums max-sm:whitespace-normal">
                          <Link href={`/journals/${row.id}`} className="block font-semibold text-primary underline-offset-4 hover:underline max-md:min-h-11 max-sm:text-xs">
                            {row.reference}
                            <span className="block text-xs font-normal text-muted-foreground">
                              <span className="lg:hidden">
                                {kinds(row.kind)}
                                <br />
                              </span>
                              {dates.dateTime(row.at)}
                            </span>
                          </Link>
                        </TableCell>
                        <TableCell className="whitespace-normal max-lg:hidden">{kinds(row.kind)}</TableCell>
                        <TableCell className="whitespace-normal max-md:hidden">{row.party ?? "–"}</TableCell>
                        <TableCell className="money text-right max-md:pr-4">
                          {formatDigits(row.total)}
                          {row.status === "reversed" ? (
                            <span className="mt-1 block md:hidden">
                              <StatusLabel status="reversed" />
                            </span>
                          ) : null}
                        </TableCell>
                        <TableCell className="pr-4 max-md:hidden">
                          <StatusLabel status={row.status} />
                        </TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
                <MoreButton query={query} />
              </Panel>
            )}
          </div>
        )}
      </Loaded>
    </LedgerPage>
  );
}

export function LedgerAccountPage({ account }: { account: string }) {
  const t = useTranslations("Ledger");
  const gl = useTranslations("Gl");
  const kinds = useTranslations("JournalKinds");
  const dates = useDates();
  const query = useBankPages<never, number, LedgerEntries>("ledger_entries", { p_account: account }, (next) => ({ p_before: next }));
  const first = query.data?.pages[0];
  const entries = query.data?.pages.flatMap((page) => ("entries" in page ? page.entries : [])) ?? [];
  return (
    <LedgerPage>
      <Loaded query={{ ...query, data: first }} page="ledger" rows={8}>
        {({ account: info, balance }) => (
          <div className="grid grid-cols-1 gap-4">
            <div className="flex flex-wrap items-end justify-between gap-4">
              <div>
                <h2 className="text-base font-semibold">{info.customer?.name ?? gl(info.key)}</h2>
                <p className="text-muted-foreground tabular-nums">
                  {info.customer ? `${gl(info.key)} ${info.customer.number}` : `${t(info.type)} ${info.code}`}
                </p>
              </div>
              <div className="text-right">
                <p className="text-xs text-muted-foreground">{t("balance")}</p>
                <Money value={balance} className="text-xl font-bold" />
              </div>
            </div>
            {entries.length === 0 ? (
              <StateMessage kind="empty" title={t("noEntriesTitle")} body={t("noEntriesBody")} />
            ) : (
              <Panel className="overflow-hidden">
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead className="pl-4">{t("reference")}</TableHead>
                      <TableHead className="max-lg:hidden">{t("party")}</TableHead>
                      <TableHead className="text-right max-md:hidden">{t("debit")}</TableHead>
                      <TableHead className="text-right max-md:hidden">{t("credit")}</TableHead>
                      <TableHead className="pr-4 text-right md:hidden">{t("amount")}</TableHead>
                      <TableHead className="pr-4 text-right max-md:hidden">{t("balance")}</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {entries.map((entry) => (
                      <TableRow key={entry.id}>
                        <TableCell className="pl-4 tabular-nums max-sm:whitespace-normal">
                          <Link href={`/journals/${entry.journalId}`} className="block font-semibold text-primary underline-offset-4 hover:underline max-md:min-h-11 max-sm:text-xs">
                            {entry.reference}
                            <span className="block text-xs font-normal text-muted-foreground">
                              {kinds(entry.kind)}
                              <br />
                              {dates.dateTime(entry.at)}
                            </span>
                          </Link>
                        </TableCell>
                        <TableCell className="whitespace-normal max-lg:hidden">{entry.name ?? "–"}</TableCell>
                        <TableCell className="money text-right max-md:hidden">{entry.side === "debit" ? formatDigits(entry.amount) : ""}</TableCell>
                        <TableCell className="money text-right max-md:hidden">{entry.side === "credit" ? formatDigits(entry.amount) : ""}</TableCell>
                        <TableCell className="money pr-4 text-right md:hidden">
                          {formatDigits(entry.amount)}
                          <span className="block text-xs text-muted-foreground">
                            {t(entry.side)}
                            <br />
                            {t("balance")} {formatDigits(entry.balance)}
                          </span>
                        </TableCell>
                        <TableCell className="money pr-4 text-right max-md:hidden">{formatDigits(entry.balance)}</TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
                <MoreButton query={query} />
              </Panel>
            )}
          </div>
        )}
      </Loaded>
    </LedgerPage>
  );
}
