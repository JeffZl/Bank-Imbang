"use client";

import { useQueryClient } from "@tanstack/react-query";
import { Check, Circle, LoaderCircle, X } from "lucide-react";
import Link from "next/link";
import { useTranslations } from "next-intl";
import { useEffect, useRef, useState } from "react";
import { Loaded, Panel, Section } from "@/components/bank/page";
import { Money, useCodeText, useDates, usePersonText } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import { closingSteps, type ClosingStep, type DayClosing, type StepResult } from "@/lib/bank";
import type { Reply } from "@/lib/sandbox";
import { callApi } from "@/lib/supabase-browser";
import { cn } from "@/lib/utils";

const pause = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

/** The bank's own date, and closing it. */
export function DayClosingSection() {
  const query = useBank<DayClosing>("day_closing", {}, { every: 30_000 });
  return (
    <Loaded query={query} page="operations" rows={4}>
      {(data) => <Closing key={data.canAct ? "act" : "read"} loaded={data} reload={query.refetch} />}
    </Loaded>
  );
}

function Closing({ loaded, reload }: { loaded: DayClosing; reload: () => unknown }) {
  const t = useTranslations("Closing");
  const dates = useDates();
  const person = usePersonText();
  const codeText = useCodeText();
  const checks = useTranslations("Proof");
  const client = useQueryClient();
  const [live, setLive] = useState<DayClosing | null>(null);
  const [running, setRunning] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  const data = live ?? loaded;
  const { run } = data;
  const closing = data.status === "closing";
  const lastDay = data.date === data.monthEnd;

  /**
   * The server does what fits in a second or two and answers with where it is.
   * Each step is done once, so asking again after a lost answer is always safe,
   * and so is leaving this page.
   */
  async function goOn() {
    setRunning(true);
    setMessage(null);
    while (mounted.current) {
      const reply = (await callApi<DayClosing>("continue_closing")) as Reply<DayClosing>;
      if (reply.code === "failed") {
        setMessage(t("reconnecting"));
        await pause(2_000);
        continue;
      }
      setMessage(null);
      if (!("date" in reply)) {
        setMessage(codeText(reply.code));
        break;
      }
      setLive(reply);
      if (reply.status === "open" || reply.run?.status === "failed") break;
    }
    if (!mounted.current) return;
    setRunning(false);
    await client.invalidateQueries();
    setLive(null);
  }

  async function start(toMonthEnd: boolean) {
    setRunning(true);
    setMessage(null);
    const reply = (await callApi<DayClosing>("close_day", { p_to_month_end: toMonthEnd })) as Reply<DayClosing>;
    if (!("date" in reply)) {
      // Without an answer the day may be closing already. Loading again shows it.
      setMessage(reply.code === "failed" ? t("noAnswer") : codeText(reply.code));
      setRunning(false);
      await reload();
      return;
    }
    setLive(reply);
    await goOn();
  }

  return (
    <Section title={t("title")}>
      <Panel className="grid gap-4 p-4">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="grid gap-1">
            <p className="text-xs text-muted-foreground">{t("businessDate")}</p>
            <p className="text-xl font-semibold tabular-nums">{dates.date(data.date)}</p>
          </div>
          <StatusLabel status={closing ? "closing" : "open"} />
        </div>
        <p className="max-w-prose text-muted-foreground">{t(closing ? "closingBody" : "openBody")}</p>
        {data.canAct && !closing && data.tellers.length > 0 ? (
          <p className="rounded-md bg-waiting-subtle p-3 text-waiting">
            {t("drawersOpen", { names: data.tellers.join(", ") })}{" "}
            <Link href="/cash" className="font-semibold underline underline-offset-4">
              {t("openCash")}
            </Link>
          </p>
        ) : null}
        {data.canAct && !closing && data.waiting > 0 ? <p className="text-waiting">{t("waiting", { count: data.waiting })}</p> : null}
        {data.canAct ? (
          <div className="flex flex-wrap gap-2">
            {closing ? (
              running ? (
                <Button disabled>{t("running")}</Button>
              ) : (
                <Button onClick={() => void goOn()}>{t(run?.status === "failed" ? "tryAgain" : "goOn")}</Button>
              )
            ) : (
              <>
                <Button disabled={running || data.tellers.length > 0} onClick={() => void start(false)}>
                  {t("closeDay", { date: dates.date(data.date) })}
                </Button>
                {lastDay ? null : (
                  <Button variant="outline" disabled={running || data.tellers.length > 0} onClick={() => void start(true)}>
                    {t("closeMonth", { date: dates.date(data.monthEnd) })}
                  </Button>
                )}
              </>
            )}
          </div>
        ) : (
          <p className="text-muted-foreground">{t("readOnly")}</p>
        )}
        <p role="status" className="empty:hidden">
          {message}
        </p>
      </Panel>
      {run ? (
        <Panel className="overflow-hidden">
          <div className="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-1 border-b px-4 py-3">
            <h3 className="font-semibold">{t(run.status === "done" ? "closedOn" : "closingOn", { date: dates.date(run.date) })}</h3>
            <p className="text-xs text-muted-foreground">
              {run.status !== "done" && run.until !== run.date ? t("until", { date: dates.date(run.until) }) : person(run.by)}
            </p>
          </div>
          <ol>
            {closingSteps.map((step, index) => {
              const done = run.steps[step];
              const next = !done && closingSteps.slice(0, index).every((name) => run.steps[name]?.status === "done");
              return (
                <li key={step} className="flex items-start gap-3 border-b px-4 py-2.5 last:border-b-0">
                  <StepIcon state={done?.status ?? (next && running ? "running" : "pending")} />
                  <div className="grid min-w-0 grow gap-x-4 sm:grid-cols-2">
                    <p className={cn("font-semibold", !done && !next && "font-normal text-muted-foreground")}>{t(`step_${step}`)}</p>
                    <p className={cn("text-muted-foreground sm:text-right", done?.status === "failed" && "text-destructive")}>
                      {!done ? (
                        t(next && running ? "stepRunning" : "stepPending")
                      ) : done.status === "failed" ? (
                        <>
                          {codeText(done.result.reason ?? "step_failed")}
                          {(Array.isArray(done.result.checks) ? done.result.checks : []).map((check) => (
                            <span key={check} className="block">
                              {checks(`check_${check}`)}
                            </span>
                          ))}
                        </>
                      ) : (
                        <StepOutcome step={step} result={done.result} />
                      )}
                    </p>
                  </div>
                </li>
              );
            })}
          </ol>
        </Panel>
      ) : null}
      {data.months.length > 0 ? <Months data={data} /> : null}
    </Section>
  );
}

function StepIcon({ state }: { state: "done" | "failed" | "running" | "pending" }) {
  const t = useTranslations("Closing");
  const Icon = { done: Check, failed: X, running: LoaderCircle, pending: Circle }[state];
  return (
    <Icon
      role="img"
      aria-label={t(`state_${state}`)}
      className={cn(
        "mt-0.5 size-4 shrink-0",
        { done: "text-success", failed: "text-destructive", running: "animate-spin text-waiting motion-reduce:animate-none", pending: "text-muted-foreground" }[state],
      )}
    />
  );
}

function StepOutcome({ step, result: r }: { step: ClosingStep; result: StepResult }) {
  const t = useTranslations("Closing");
  const dates = useDates();
  switch (step) {
    case "requests":
      return r.expired ? t("result_requests", { count: r.expired }) : t("result_nothing");
    case "clearing":
      return r.items ? (
        <>
          {t("result_clearing", { count: r.items })}, <Money value={r.amount ?? 0} />
        </>
      ) : (
        t("result_nothing")
      );
    case "payments": {
      const loans = typeof r.loans === "object" ? r.loans : { paid: 0, missed: 0 };
      const deposits = r.deposits ?? { matured: 0, renewed: 0, waiting: 0 };
      const lines = [
        r.done || r.failed ? t("result_payments", { done: r.done ?? 0, failed: r.failed ?? 0 }) : null,
        deposits.matured + deposits.renewed + deposits.waiting > 0 ? t("result_deposits", deposits) : null,
        loans.paid + loans.missed > 0 ? t("result_loans", loans) : null,
      ].filter((line) => line !== null);
      return lines.length === 0 ? t("result_nothing") : lines.map((line) => <span key={line} className="block">{line}</span>);
    }
    case "interest":
      return (
        <>
          <Money value={r.amount ?? 0} />, {t("result_accounts", { count: r.accounts ?? 0 })}
          {typeof r.loans === "number" && r.loans > 0 ? (
            <span className="block">
              {t("result_loanInterest")} <Money value={r.loans} />
            </span>
          ) : null}
        </>
      );
    case "month_end":
      return r.skipped ? (
        t("result_notMonthEnd")
      ) : (
        <>
          {t("interest")} <Money value={r.interest ?? 0} />
        </>
      );
    case "dormant":
      return r.accounts ? t("result_accounts", { count: r.accounts }) : t("result_nothing");
    case "books":
      return t("result_books", { count: typeof r.checks === "number" ? r.checks : 0 });
    case "next_day":
      return r.date ? dates.date(r.date) : null;
  }
}

/** What each month's end paid and took. Amounts sit below each other on a phone. */
function Months({ data }: { data: DayClosing }) {
  const t = useTranslations("Closing");
  const dates = useDates();
  return (
    <Panel className="overflow-hidden">
      <h3 className="border-b px-4 py-3 font-semibold">{t("months")}</h3>
      <ul>
        {data.months.map((month) => (
          <li key={month.date} className="grid gap-x-4 gap-y-1 border-b px-4 py-2.5 last:border-b-0 md:grid-cols-4">
            <p className="font-semibold tabular-nums">{dates.date(month.date)}</p>
            <dl className="contents">
              {(["interest", "tax", "fees"] as const).map((key) => (
                <div key={key} className="flex justify-between gap-4 md:block md:text-right">
                  <dt className="text-xs text-muted-foreground">{t(key)}</dt>
                  <dd>
                    <Money value={month[key]} />
                  </dd>
                </div>
              ))}
            </dl>
          </li>
        ))}
      </ul>
    </Panel>
  );
}
