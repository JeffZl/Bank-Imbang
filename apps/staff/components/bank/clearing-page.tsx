"use client";

import { ChevronRight, CircleCheck, CircleX } from "lucide-react";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { AmountField } from "@/components/bank/inputs";
import { useMoney } from "@/components/bank/money";
import { Field, Loaded, Page, Panel, Section, Tabs } from "@/components/bank/page";
import { Money, useCodeText, useDates, usePersonText } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { StateMessage } from "@/components/states";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import type { Clearing, ClearingItem } from "@/lib/bank";
import { formatRupiah } from "@/lib/money";
import { cn } from "@/lib/utils";

/** Money on its way to and from other banks, and what explains it. */
export function ClearingPage() {
  const t = useTranslations("Clearing");
  const nav = useTranslations("Navigation");
  const view = useSearchParams().get("view");
  const tab = view === "closed" || view === "incoming" ? view : "open";
  // Silence sends no update, so a transfer without an answer is found by looking.
  const query = useBank<Clearing>("clearing", {}, { every: 30_000 });
  return (
    <Page title={nav("clearing")} intro={t("intro")}>
      <Loaded query={query} page="clearing">
        {(clearing) => (
          <div className="grid max-w-4xl grid-cols-1 gap-6">
            <Explained clearing={clearing} />
            <Tabs
              label={nav("clearing")}
              current={tab === "open" ? "/clearing" : `/clearing?view=${tab}`}
              tabs={[
                { href: "/clearing", name: t("tabOpen") },
                { href: "/clearing?view=closed", name: t("tabClosed") },
                { href: "/clearing?view=incoming", name: t("tabIncoming") },
              ]}
            />
            {tab === "open" ? <OnTheirWay clearing={clearing} /> : tab === "closed" ? <Closed clearing={clearing} /> : <Incoming clearing={clearing} />}
          </div>
        )}
      </Loaded>
    </Page>
  );
}

/** The ledger's number beside the transfers behind it. */
function Explained({ clearing }: { clearing: Clearing }) {
  const t = useTranslations("Clearing");
  const same = clearing.balance === clearing.explained;
  const Icon = same ? CircleCheck : CircleX;
  return (
    <Panel className="grid gap-3 p-4">
      <dl className="grid grid-cols-2 divide-x">
        <div className="pr-4">
          <dt className="text-muted-foreground">{t("balance")}</dt>
          <dd>
            <Money value={clearing.balance} className="text-base font-semibold" />
          </dd>
        </div>
        <div className="pl-4 text-right">
          <dt className="text-muted-foreground">{t("explained")}</dt>
          <dd>
            <Money value={clearing.explained} className="text-base font-semibold" />
          </dd>
        </div>
      </dl>
      <p className={cn("flex items-start gap-2", same ? "text-success" : "text-destructive")}>
        <Icon aria-hidden className="mt-0.5 size-4 shrink-0" />
        {t(same ? "agrees" : "differs")}
      </p>
    </Panel>
  );
}

function OnTheirWay({ clearing }: { clearing: Clearing }) {
  const t = useTranslations("Clearing");
  const person = usePersonText();
  const dates = useDates();
  const { open, batches, canAct } = clearing;
  const stuck = open.filter((item) => item.status === "stuck");
  const waiting = open.filter((item) => item.status === "waiting");
  const sent = open.filter((item) => item.status === "sent");
  return (
    <div className="grid grid-cols-1 gap-8">
      {canAct ? null : <p className="text-muted-foreground">{t("readOnly")}</p>}
      {stuck.length > 0 ? (
        <Section title={t("stuckTitle")}>
          <p className="max-w-prose text-muted-foreground">{t("stuckBody")}</p>
          <Items items={stuck} canAsk={canAct} />
        </Section>
      ) : null}
      <Section title={t("batchTitle")} action={canAct && waiting.length > 0 ? <SendBatch items={waiting} /> : null}>
        <p className="max-w-prose text-muted-foreground">{t(waiting.length > 0 ? "batchBody" : "batchEmpty")}</p>
        {waiting.length > 0 ? <Items items={waiting} /> : null}
      </Section>
      <Section title={t("sentTitle")}>
        {sent.length > 0 ? <Items items={sent} /> : <p className="text-muted-foreground">{t("sentEmpty")}</p>}
      </Section>
      <Section title={t("batches")}>
        {batches.length === 0 ? (
          <p className="text-muted-foreground">{t("noBatches")}</p>
        ) : (
          <Panel className="overflow-hidden">
            <ul>
              {batches.map((batch) => (
                <li key={batch.id} className="flex items-center justify-between gap-3 border-b px-4 py-2 last:border-b-0">
                  <span className="grid min-w-0">
                    <span className="font-semibold wrap-break-word">{batch.reference}</span>
                    <span className="text-xs text-muted-foreground">
                      {dates.dateTime(batch.at)}
                      <br />
                      {person(batch.by)}
                    </span>
                  </span>
                  <span className="grid shrink-0 justify-items-end">
                    <Money value={batch.total} />
                    <span className="text-xs text-muted-foreground">{t("batchItems", { count: batch.items })}</span>
                  </span>
                </li>
              ))}
            </ul>
          </Panel>
        )}
      </Section>
    </div>
  );
}

function SendBatch({ items }: { items: ClearingItem[] }) {
  const t = useTranslations("Clearing");
  const codeText = useCodeText();
  const { busy, decide } = useMoney();
  const [sending, setSending] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  // Sending twice is harmless: the second time nothing is waiting.
  async function send() {
    setSending(true);
    const reply = await decide("send_batch", {});
    setSending(false);
    setMessage(reply.code === "ok" ? null : codeText(reply.code));
  }
  return (
    <div className="grid justify-items-end gap-1">
      <Button disabled={busy} onClick={() => void send()}>
        {sending ? t("sending") : t("send", { amount: formatRupiah(items.reduce((sum, item) => sum + item.amount, 0)) })}
      </Button>
      <p role="status" className="text-destructive empty:hidden">
        {message}
      </p>
    </div>
  );
}

/** Transfers as rows. Each opens the journal that took the money out. */
export function Items({ items, canAsk = false }: { items: ClearingItem[]; canAsk?: boolean }) {
  const t = useTranslations("Clearing");
  const methods = useTranslations("Transfers");
  const dates = useDates();
  return (
    <Panel className="overflow-hidden">
      <ul>
        {items.map((item) => (
          <li key={item.id} className="border-b last:border-b-0">
            <Link
              href={`/journals/${item.closingJournalId ?? item.journalId}`}
              className="flex min-h-14 items-center gap-3 px-4 py-2 -outline-offset-2 transition-colors hover:bg-primary-subtle"
            >
              <span className="grid min-w-0 grow">
                <span className="truncate font-semibold">{item.to.name}</span>
                <span className="text-xs text-muted-foreground">
                  {item.to.bank}, {methods(item.kind)}
                  <br />
                  {item.from.name}
                  <br />
                  {item.answeredAt
                    ? t("answeredAt", { time: dates.dateTime(item.answeredAt) })
                    : item.sentAt
                      ? t("sentAt", { time: dates.dateTime(item.sentAt) })
                      : t("madeAt", { time: dates.dateTime(item.createdAt) })}
                </span>
              </span>
              <span className="grid shrink-0 justify-items-end gap-1">
                <Money value={item.amount} className="font-semibold" />
                <StatusLabel status={item.status} />
              </span>
              <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
            </Link>
            {item.asking ? (
              <p className="px-4 pb-3 text-waiting">{t("asking")}</p>
            ) : canAsk && item.status === "stuck" ? (
              <Ask id={item.id} />
            ) : null}
          </li>
        ))}
      </ul>
    </Panel>
  );
}

function Ask({ id }: { id: number }) {
  const t = useTranslations("Clearing");
  const codeText = useCodeText();
  const { busy, decide } = useMoney();
  const [message, setMessage] = useState<string | null>(null);
  return (
    <div className="flex flex-wrap items-center gap-3 px-4 pb-3">
      <Button
        variant="outline"
        disabled={busy}
        onClick={() => void decide("ask_bank", { p_transfer: id }).then((reply) => setMessage(reply.code === "ok" ? null : codeText(reply.code)))}
      >
        {t("ask")}
      </Button>
      <p role="status" className="text-destructive empty:hidden">
        {message}
      </p>
    </div>
  );
}

function Closed({ clearing }: { clearing: Clearing }) {
  const t = useTranslations("Clearing");
  return clearing.closed.length === 0 ? (
    <StateMessage kind="empty" title={t("closedEmpty")} body={t("closedEmptyBody")} />
  ) : (
    <Items items={clearing.closed} />
  );
}

function Incoming({ clearing }: { clearing: Clearing }) {
  const t = useTranslations("Clearing");
  const dates = useDates();
  // Whoever sent something last, so the money arrives where the visitor is looking.
  const [latest] = [...clearing.open, ...clearing.closed].sort((a, b) => b.createdAt.localeCompare(a.createdAt));
  return (
    <div className="grid grid-cols-1 gap-8">
      {clearing.canAct ? <Simulate suggestion={latest?.from.number ?? ""} /> : null}
      {clearing.incoming.length === 0 ? (
        <StateMessage kind="empty" title={t("incomingEmpty")} body={t("incomingEmptyBody")} />
      ) : (
        <Panel className="overflow-hidden">
          <ul>
            {clearing.incoming.map((item) => (
              <li key={item.id} className="border-b last:border-b-0">
                <Link
                  href={`/journals/${item.journalId}`}
                  className="flex min-h-14 items-center gap-3 px-4 py-2 -outline-offset-2 transition-colors hover:bg-primary-subtle"
                >
                  <span className="grid min-w-0 grow">
                    <span className="truncate font-semibold">{item.to.name}</span>
                    <span className="text-xs text-muted-foreground">
                      {item.from.name}, {item.from.bank}
                      <br />
                      {dates.dateTime(item.at)}
                    </span>
                  </span>
                  <Money value={item.amount} className="shrink-0 font-semibold" />
                  <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
                </Link>
              </li>
            ))}
          </ul>
        </Panel>
      )}
    </div>
  );
}

/** Other banks do not really exist, so operations plays one. */
function Simulate({ suggestion }: { suggestion: string }) {
  const t = useTranslations("Clearing");
  const codeText = useCodeText();
  const { busy, send } = useMoney();
  const [number, setNumber] = useState(suggestion);
  const [amount, setAmount] = useState("1000000");
  const [result, setResult] = useState<{ ok: boolean; text: string } | null>(null);
  return (
    <Section title={t("simulate")}>
      <p className="max-w-prose text-muted-foreground">{t("simulateBody")}</p>
      <form
        className="grid gap-3 md:grid-cols-2"
        onSubmit={(event) => {
          event.preventDefault();
          void send("simulate_incoming", { p_number: number, p_amount: Number(amount) }).then((reply) =>
            setResult(reply.code === "ok" ? { ok: true, text: t("received") } : { ok: false, text: codeText(reply.code) }),
          );
        }}
      >
        <Field id="incoming-number" label={t("account")} hint={t("accountHint")}>
          <Input
            id="incoming-number"
            className="tabular-nums"
            inputMode="numeric"
            autoComplete="off"
            required
            aria-describedby="incoming-number-hint"
            value={number}
            onChange={(event) => setNumber(event.target.value.replace(/\D/g, "").slice(0, 10))}
          />
        </Field>
        <AmountField id="incoming-amount" label={t("amount")} value={amount} onChange={setAmount} />
        <div className="flex flex-wrap items-center gap-3 md:col-span-2">
          <Button type="submit" disabled={busy || number.length !== 10 || amount === ""}>
            {t("receive")}
          </Button>
          <p role="status" className={cn("empty:hidden", result?.ok ? "text-success" : "text-destructive")}>
            {result?.text}
          </p>
        </div>
      </form>
    </Section>
  );
}
