"use client";

import Link from "next/link";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { useMoney, type MoneyReply } from "@/components/bank/money";
import { DayClosingSection } from "@/components/bank/day-closing";
import { Loaded, Page, Panel, Section } from "@/components/bank/page";
import { Money, useCodeText, useDates } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import type { Schedule, Schedules } from "@/lib/bank";

/** Closing the day, and the scheduled transfers that can also run before it. */
export function OperationsPage() {
  const t = useTranslations("Operations");
  const nav = useTranslations("Navigation");
  const query = useBank<Schedules>("scheduled_payments", {}, { every: 60_000 });
  return (
    <Page title={nav("operations")} intro={t("intro")}>
      <Loaded query={query} page="operations">
        {(data) => (
          <div className="grid max-w-4xl grid-cols-1 gap-8">
            <DayClosingSection />
            {data.canAct ? null : <p className="text-muted-foreground">{t("readOnly")}</p>}
            <Due data={data} />
            {data.ran.length > 0 ? (
              <Section title={t("ran")}>
                <List items={data.ran} result />
              </Section>
            ) : null}
            <Section title={t("next")}>
              {data.next.length > 0 ? <List items={data.next} /> : <p className="text-muted-foreground">{t("nextEmpty")}</p>}
            </Section>
          </div>
        )}
      </Loaded>
    </Page>
  );
}

function Due({ data }: { data: Schedules }) {
  const t = useTranslations("Operations");
  const dates = useDates();
  const codeText = useCodeText();
  const { busy, decide } = useMoney();
  const [running, setRunning] = useState(false);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);
  // Running twice is harmless: every date of a schedule is paid once.
  async function run() {
    setRunning(true);
    const reply = (await decide("run_schedules", {})) as MoneyReply & { done?: number; failed?: number; left?: number };
    setRunning(false);
    setMessage(
      reply.code === "ok"
        ? {
            ok: true,
            text: [t("result", { done: reply.done ?? 0, failed: reply.failed ?? 0 }), reply.left ? t("left", { count: reply.left }) : ""].join(" ").trim(),
          }
        : { ok: false, text: codeText(reply.code) },
    );
  }
  return (
    <Section
      title={t("due", { date: dates.date(data.date) })}
      action={
        data.canAct && data.due.length > 0 ? (
          <Button disabled={busy} onClick={() => void run()}>
            {running ? t("running") : t("run", { count: data.due.length })}
          </Button>
        ) : null
      }
    >
      <p className="max-w-prose text-muted-foreground">{t(data.due.length > 0 ? "dueBody" : "dueEmpty")}</p>
      <p role="status" className={message?.ok ? "text-success empty:hidden" : "text-destructive empty:hidden"}>
        {message?.text}
      </p>
      {data.due.length > 0 ? <List items={data.due} /> : null}
    </Section>
  );
}

function List({ items, result = false }: { items: Schedule[]; result?: boolean }) {
  const t = useTranslations("Operations");
  const methods = useTranslations("Transfers");
  const dates = useDates();
  const codeText = useCodeText();
  return (
    <Panel className="overflow-hidden">
      <ul>
        {items.map((item) => {
          const sent = item.lastCode === "ok" || item.lastCode === "held";
          const date = result ? item.lastDate : item.nextDate;
          const content = (
            <>
              <span className="grid min-w-0 grow">
                <span className="truncate font-semibold">{item.from.name}</span>
                <span className="text-xs text-muted-foreground">
                  {t("to", { name: item.to.name })}
                  <br />
                  {item.kind === "internal" ? t("inside") : `${item.to.bank}, ${methods(item.kind)}`}
                  <br />
                  {[date ? dates.date(date) : null, t(item.repeat)].filter(Boolean).join(", ")}
                  {result && !sent && item.lastCode ? (
                    <>
                      <br />
                      <span className="text-destructive">{codeText(item.lastCode)}</span>
                    </>
                  ) : null}
                </span>
              </span>
              <span className="grid shrink-0 justify-items-end gap-1">
                <Money value={item.amount} className="font-semibold" />
                {result ? <StatusLabel status={item.lastCode === "held" ? "held" : sent ? "completed" : "failed"} /> : null}
              </span>
            </>
          );
          const style = "flex min-h-14 items-center gap-3 px-4 py-2";
          return (
            <li key={item.id} className="border-b last:border-b-0">
              {result && item.lastCode === "ok" && item.lastTransferId ? (
                <Link href={`/journals/t${item.lastTransferId}`} className={`${style} -outline-offset-2 transition-colors hover:bg-primary-subtle`}>
                  {content}
                </Link>
              ) : (
                <div className={style}>{content}</div>
              )}
            </li>
          );
        })}
      </ul>
    </Panel>
  );
}
