"use client";

import { ArrowLeft, ChevronRight } from "lucide-react";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { useMoney } from "@/components/bank/money";
import { Details, Loaded, MoreButton, Page, Panel, ReasonForm, Tabs } from "@/components/bank/page";
import { Money, useCodeText, useDates, usePersonText, useProductText } from "@/components/bank/text";
import { useBankPages } from "@/components/bank/use-bank";
import { StateMessage } from "@/components/states";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import type { AccountRef, FraudCase, FraudNumbers, FraudRule } from "@/lib/bank";
import { formatRupiah } from "@/lib/money";
import type { Reply } from "@/lib/sandbox";
import { cn } from "@/lib/utils";

type Answer = { items: FraudCase[]; next: number | null; canDecide: boolean; rules: FraudNumbers; frozen: AccountRef[] };

const useCases = (open: boolean) =>
  useBankPages<FraudCase, number, Omit<Answer, "items" | "next">>("fraud_cases", { p_open: open }, (next) => ({ p_before: next }));

export function FraudPage() {
  const t = useTranslations("Fraud");
  const nav = useTranslations("Navigation");
  const params = useSearchParams();
  const view = params.get("view");
  const tab = view === "done" || view === "frozen" ? view : "open";
  const id = Number(params.get("id")) || undefined;
  const open = useCases(true);
  const closed = useCases(false);
  const query = tab === "done" ? closed : open;
  const all = (q: typeof open) => q.data?.pages.flatMap((page) => ("items" in page ? page.items : [])) ?? [];
  // After a decision the case moves to the other list and stays open here.
  const selected = tab === "frozen" ? undefined : [...all(open), ...all(closed)].find((item) => item.id === id);
  const back = tab === "open" ? "/fraud" : `/fraud?view=${tab}`;

  return (
    <Page title={nav("fraud")} intro={t("intro")}>
      <div className="grid grid-cols-1 items-start gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,28rem)]">
        <div className={cn("grid grid-cols-1 gap-4", selected && "max-lg:hidden", tab === "frozen" && "lg:col-span-2 lg:max-w-3xl")}>
          <Tabs
            label={nav("fraud")}
            current={back}
            tabs={[
              { href: "/fraud", name: t("tabOpen") },
              { href: "/fraud?view=done", name: t("tabDone") },
              { href: "/fraud?view=frozen", name: t("tabFrozen") },
            ]}
          />
          <Loaded page="fraud" query={{ ...query, data: query.data?.pages[0] as Reply<Answer> | undefined }}>
            {(first) =>
              tab === "frozen" ? (
                <Frozen accounts={first.frozen} />
              ) : all(query).length === 0 ? (
                <StateMessage kind="empty" title={t(tab === "done" ? "emptyDone" : "emptyTitle")} body={t("emptyBody")} />
              ) : (
                <Panel className="overflow-hidden">
                  <CaseList cases={all(query)} selected={id} done={tab === "done"} />
                  <MoreButton query={query} />
                </Panel>
              )
            }
          </Loaded>
        </div>
        {selected ? (
          <div className="grid grid-cols-1 gap-3 lg:sticky lg:top-18">
            <Button variant="ghost" className="-ml-3 justify-self-start lg:hidden" asChild>
              <Link href={back}>
                <ArrowLeft aria-hidden />
                {t("backToList")}
              </Link>
            </Button>
            <CaseDetail key={selected.id} item={selected} answer={open.data?.pages[0] as Partial<Answer> | undefined} />
          </div>
        ) : tab === "frozen" || all(query).length === 0 ? null : (
          <p className="text-muted-foreground max-lg:hidden">{t("chooseOne")}</p>
        )}
      </div>
    </Page>
  );
}

/** Cases as rows: who it is about, what matched, and money that waits. */
export function CaseList({ cases, selected, done = false }: { cases: FraudCase[]; selected?: number; done?: boolean }) {
  const t = useTranslations("Fraud");
  const dates = useDates();
  return (
    <ul>
      {cases.map((item) => (
        <li key={item.id} className="border-b last:border-b-0">
          <Link
            href={`/fraud?${done ? "view=done&" : ""}id=${item.id}`}
            scroll={false}
            aria-current={item.id === selected ? "true" : undefined}
            className="flex min-h-14 items-center gap-3 px-4 py-2 -outline-offset-2 transition-colors hover:bg-primary-subtle aria-[current=true]:bg-primary-subtle"
          >
            <span className="grid min-w-0 grow">
              <span className="truncate font-semibold">{item.customer.name}</span>
              <span className="text-xs text-muted-foreground">
                {item.alerts.map((alert) => t(`short_${alert.rule}`)).join(", ")}
                <br />
                {dates.dateTime(item.openedAt)}
              </span>
            </span>
            <span className="grid shrink-0 justify-items-end gap-1 text-right">
              {item.held > 0 ? (
                <>
                  <Money value={item.held} className="font-semibold" />
                  <span className="text-xs text-waiting">{t("onHold")}</span>
                </>
              ) : null}
              {item.status === "open" ? null : <StatusLabel status={item.status} />}
            </span>
            <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
          </Link>
        </li>
      ))}
    </ul>
  );
}

/** The rule that matched, with the bank's own numbers. */
function useRuleText(numbers?: FraudNumbers) {
  const t = useTranslations("Fraud");
  return (rule: FraudRule) => {
    if (!numbers) return t(`short_${rule}`);
    const { large_from, near_from, pass_from, ...rest } = numbers;
    return t(`rule_${rule}`, {
      ...rest,
      large: formatRupiah(Number(large_from)),
      near: formatRupiah(Number(near_from)),
      pass: formatRupiah(Number(pass_from)),
    });
  };
}

function CaseDetail({ item, answer }: { item: FraudCase; answer?: Partial<Answer> }) {
  const t = useTranslations("Fraud");
  const dates = useDates();
  const person = usePersonText();
  const product = useProductText();
  const rule = useRuleText(answer?.rules);
  return (
    <Panel>
      <div className="grid gap-1 border-b p-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h2 className="text-base font-semibold">
            <Link href={`/customers/${item.customer.id}`} className="underline-offset-4 hover:underline max-md:inline-flex max-md:min-h-11 max-md:items-center">
              {item.customer.name}
            </Link>
          </h2>
          {item.status === "open" ? null : <StatusLabel status={item.status} />}
        </div>
        {item.held > 0 ? (
          <p className="text-waiting">{t("heldBody", { amount: formatRupiah(item.held) })}</p>
        ) : null}
        <ul className="grid gap-1">
          {item.accounts.map((account) => (
            <li key={account.id} className="flex flex-wrap items-center justify-between gap-2 text-muted-foreground tabular-nums">
              {product(account.product)} {account.number}
              {account.status === "active" ? null : <StatusLabel status={account.status} />}
            </li>
          ))}
        </ul>
      </div>
      <ol>
        {item.alerts.map((alert) => (
          <li key={alert.id} className="grid gap-3 border-b p-4">
            <div>
              <h3 className="font-semibold">{t(`short_${alert.rule}`)}</h3>
              <p className="text-muted-foreground">{rule(alert.rule)}</p>
            </div>
            <ul className="grid">
              {alert.transfers.map((transfer) => {
                const content = (
                  <>
                    <span className="grid min-w-0">
                      <span className="truncate">{transfer.toBank ? `${transfer.to}, ${transfer.toBank}` : transfer.to}</span>
                      <span className="text-xs text-muted-foreground">{dates.dateTime(transfer.at)}</span>
                    </span>
                    <span className="grid shrink-0 justify-items-end gap-1">
                      <Money value={transfer.amount} />
                      {transfer.status === "completed" ? null : <StatusLabel status={transfer.status} />}
                    </span>
                  </>
                );
                const style = "flex min-h-11 items-center justify-between gap-3 py-1";
                return (
                  <li key={transfer.id}>
                    {transfer.posted ? (
                      <Link href={`/journals/t${transfer.id}`} className={`${style} transition-colors hover:bg-primary-subtle`}>
                        {content}
                      </Link>
                    ) : (
                      <div className={style}>{content}</div>
                    )}
                  </li>
                );
              })}
            </ul>
          </li>
        ))}
      </ol>
      {item.status !== "open" ? (
        <div className="p-4">
          <Details
            rows={[
              [t("decidedBy"), person(item.decidedBy)],
              [t("decidedAt"), item.decidedAt ? dates.dateTime(item.decidedAt) : null],
              [t("note"), item.note],
            ]}
          />
        </div>
      ) : answer?.canDecide ? (
        <Decision item={item} />
      ) : (
        <p className="p-4 text-muted-foreground">{t("waitingForOfficer")}</p>
      )}
    </Panel>
  );
}

function Decision({ item }: { item: FraudCase }) {
  const t = useTranslations("Fraud");
  const codeText = useCodeText();
  const { busy, decide } = useMoney();
  const [action, setAction] = useState<"clear" | "freeze" | null>(null);
  const [message, setMessage] = useState<string | null>(null);

  async function send(note: string) {
    setMessage(null);
    const reply = await decide("decide_case", { p_id: item.id, p_action: action, p_note: note });
    // The page loads the case again and shows its new status.
    if (reply.code !== "ok") setMessage(codeText(reply.code));
  }
  return (
    <div className="grid gap-3 p-4">
      {action ? (
        <ReasonForm
          key={action}
          id="case-note"
          label={t("note")}
          hint={t(action === "clear" ? (item.held > 0 ? "clearHintHeld" : "clearHint") : "freezeHint")}
          submit={t(action === "clear" ? "clearNow" : "freezeNow")}
          cancel={t("back")}
          destructive={action === "freeze"}
          onSubmit={send}
          onCancel={() => setAction(null)}
        />
      ) : (
        <div className="flex flex-wrap gap-2">
          <Button disabled={busy} onClick={() => setAction("clear")}>
            {t("clear")}
          </Button>
          <Button variant="outline" disabled={busy} onClick={() => setAction("freeze")}>
            {t("freeze")}
          </Button>
        </div>
      )}
      <p role="status" className="text-destructive empty:hidden">
        {message}
      </p>
    </div>
  );
}

function Frozen({ accounts }: { accounts: AccountRef[] }) {
  const t = useTranslations("Fraud");
  const product = useProductText();
  if (accounts.length === 0) return <StateMessage kind="empty" title={t("noFrozen")} body={t("noFrozenBody")} />;
  return (
    <>
      <p className="max-w-prose text-muted-foreground">{t("frozenBody")}</p>
      <Panel className="overflow-hidden">
        <ul>
          {accounts.map((account) => (
            <li key={account.id} className="border-b last:border-b-0">
              <Link
                href={`/customers/${account.customerId}`}
                className="flex min-h-14 items-center justify-between gap-3 px-4 py-2 -outline-offset-2 transition-colors hover:bg-primary-subtle"
              >
                <span className="grid min-w-0">
                  <span className="truncate font-semibold">{account.name}</span>
                  <span className="text-xs text-muted-foreground tabular-nums">
                    {product(account.product)} {account.number}
                  </span>
                </span>
                <StatusLabel status={account.status} />
              </Link>
            </li>
          ))}
        </ul>
      </Panel>
    </>
  );
}
