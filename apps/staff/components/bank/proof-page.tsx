"use client";

import { useQueryClient } from "@tanstack/react-query";
import { CircleCheck, CircleX } from "lucide-react";
import Link from "next/link";
import { useTranslations } from "next-intl";
import { useEffect, useState } from "react";
import { Details, Loaded, Page, Panel, Section } from "@/components/bank/page";
import { Money, useCodeText, useDates } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { LoadingRows } from "@/components/states";
import { Button } from "@/components/ui/button";
import type { Books, Proof, ProofRun } from "@/lib/bank";
import { formatDigits } from "@/lib/money";
import { sendAll, type Progress } from "@/lib/proof";
import type { Reply } from "@/lib/sandbox";
import { callApi } from "@/lib/supabase-browser";
import { cn } from "@/lib/utils";

const together = 50;
// The server takes no more transfers for a test after five minutes.
const longest = 240_000;

/** What this bank claims about its books, tried in front of the visitor. */
export function ProofPage() {
  const t = useTranslations("Proof");
  const nav = useTranslations("Navigation");
  const query = useBank<Proof>("proof");
  return (
    <Page title={nav("proof")} intro={t("intro")}>
      <Loaded query={query} page="proof">
        {(proof) => (
          <div className="grid max-w-4xl grid-cols-1 gap-10">
            <LoadTest proof={proof} />
            <TapTest last={proof.tap} />
            <BookChecks />
          </div>
        )}
      </Loaded>
    </Page>
  );
}

/** True until a time has passed. */
function useWaiting(at: string | null) {
  const [now, setNow] = useState(() => Date.now());
  const waiting = at !== null && Date.parse(at) > now;
  useEffect(() => {
    if (!waiting) return;
    const timer = setInterval(() => setNow(Date.now()), 1_000);
    return () => clearInterval(timer);
  }, [waiting]);
  return waiting;
}

function LoadTest({ proof }: { proof: Proof }) {
  const t = useTranslations("Proof");
  const codeText = useCodeText();
  const dates = useDates();
  const client = useQueryClient();
  const [progress, setProgress] = useState<Progress | null>(null);
  const [result, setResult] = useState<ProofRun | null>(null);
  const [problem, setProblem] = useState<{ code: string; retryAt?: string } | null>(null);
  const waiting = useWaiting(problem?.retryAt ?? proof.retryAt);
  const shown = result ?? proof.load;
  const size = formatDigits(proof.size);

  async function start() {
    setProblem(null);
    setProgress({ done: 0, succeeded: 0, refused: 0 });
    const started = (await callApi("start_proof", { p_kind: "load" })) as { code: string; run?: number; size?: number; retryAt?: string };
    if (started.code !== "ok" || !started.run) {
      setProgress(null);
      return setProblem(started);
    }
    const run = started.run;
    const end = Date.now() + longest;
    await sendAll({
      size: started.size ?? proof.size,
      together,
      send: async (number) => (await callApi("proof_transfer", { p_run: run, p_number: number })).code,
      onProgress: setProgress,
      until: () => Date.now() < end,
    });
    const finished = await finish(run);
    if (finished) setResult(finished);
    else setProblem({ code: "failed" });
    setProgress(null);
    await client.invalidateQueries();
  }

  return (
    <Section title={t("loadTitle", { size })}>
      <p className="max-w-prose text-muted-foreground">{t("loadBody", { size })}</p>
      <div className="flex flex-wrap items-center gap-3">
        <Button disabled={progress !== null || waiting} onClick={() => void start()}>
          {progress ? t("loadRunning") : t("loadStart", { size })}
        </Button>
        {waiting && !progress ? (
          <p className="text-muted-foreground">{t("nextAt", { time: dates.time((problem?.retryAt ?? proof.retryAt)!) })}</p>
        ) : null}
      </div>
      <p role="alert" className="text-destructive empty:hidden">
        {problem ? codeText(problem.code) : null}
      </p>
      {progress ? (
        <Panel className="grid gap-3 p-4">
          <div
            role="progressbar"
            aria-label={t("loadTitle", { size })}
            aria-valuemin={0}
            aria-valuemax={proof.size}
            aria-valuenow={progress.done}
            className="h-2 overflow-hidden rounded-sm bg-border"
          >
            <div className="h-full origin-left bg-primary transition-transform" style={{ transform: `scaleX(${progress.done / proof.size})` }} />
          </div>
          <p className="tabular-nums">
            {t("progress", { done: formatDigits(progress.done), size, succeeded: formatDigits(progress.succeeded), refused: formatDigits(progress.refused) })}
          </p>
        </Panel>
      ) : shown ? (
        <Panel>
          <TwoSides
            left={{ label: t("totalBefore"), value: shown.totalBefore }}
            right={{ label: t("totalAfter"), value: shown.totalAfter }}
            ok={shown.totalBefore === shown.totalAfter}
          />
          <div className="grid gap-3 border-t p-4">
            <p>{t(shown.totalBefore === shown.totalAfter ? "totalSame" : "totalDiffers")}</p>
            <Details
              rows={[
                [t("succeeded"), formatDigits(shown.succeeded)],
                [t("refused"), formatDigits(shown.refused)],
                [t("noAnswer"), shown.succeeded + shown.refused < proof.size ? formatDigits(proof.size - shown.succeeded - shown.refused) : null],
                [t("journals"), formatDigits(shown.journals)],
                [t("seconds"), shown.seconds === null ? null : t("secondsValue", { seconds: shown.seconds })],
                [t("ranAt"), dates.dateTime(shown.startedAt)],
              ]}
            />
            {shown.journalId ? (
              <Button variant="outline" className="justify-self-start" asChild>
                <Link href={`/journals/${shown.journalId}`}>{t("openFirst")}</Link>
              </Button>
            ) : null}
          </div>
        </Panel>
      ) : null}
    </Section>
  );
}

async function finish(run: number): Promise<ProofRun | null> {
  for (let attempt = 0; attempt < 5; attempt++) {
    const reply = (await callApi("finish_proof", { p_run: run })) as { code: string; result?: ProofRun };
    if (reply.result) return reply.result;
    await new Promise((resolve) => setTimeout(resolve, 1_000));
  }
  return null;
}

const taps = [1, 2, 3, 4, 5];
type Tap = { code: string; reference?: string };

function TapTest({ last }: { last: ProofRun | null }) {
  const t = useTranslations("Proof");
  const codeText = useCodeText();
  const client = useQueryClient();
  const [answers, setAnswers] = useState<Tap[] | null>(null);
  const [result, setResult] = useState<ProofRun | null>(null);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);

  async function start() {
    setBusy(true);
    setProblem(null);
    setAnswers(null);
    setResult(null);
    const started = (await callApi("start_proof", { p_kind: "tap" })) as { code: string; run?: number };
    const run = started.run;
    if (run) {
      // The same request, five times, without waiting for an answer.
      setAnswers(await Promise.all(taps.map(async () => (await callApi("proof_transfer", { p_run: run, p_number: 1 })) as Tap)));
      const finished = await finish(run);
      setResult(finished);
      if (!finished) setProblem("failed");
      await client.invalidateQueries();
    } else setProblem(started.code);
    setBusy(false);
  }
  const shown = result ?? (answers ? null : last);
  return (
    <Section title={t("tapTitle")}>
      <p className="max-w-prose text-muted-foreground">{t("tapBody")}</p>
      <Button className="justify-self-start" disabled={busy} onClick={() => void start()}>
        {busy ? t("tapRunning") : t("tapStart")}
      </Button>
      <p role="alert" className="text-destructive empty:hidden">
        {problem ? codeText(problem) : null}
      </p>
      {answers || shown ? (
        <Panel className="grid gap-3 p-4">
          {answers ? (
            <ol className="grid gap-1">
              {answers.map((answer, i) => (
                <li key={taps[i]} className="flex flex-wrap justify-between gap-x-6">
                  <span>{t("tap", { number: taps[i] })}</span>
                  <span className="text-muted-foreground tabular-nums">{answer.reference ?? codeText(answer.code)}</span>
                </li>
              ))}
            </ol>
          ) : null}
          {shown ? (
            <div role="status" className="flex flex-wrap items-center justify-between gap-3">
              <p className="font-semibold">{t("tapResult", { count: shown.journals })}</p>
              {shown.journalId ? (
                <Button variant="outline" asChild>
                  <Link href={`/journals/${shown.journalId}`}>{t("openJournal")}</Link>
                </Button>
              ) : null}
            </div>
          ) : null}
        </Panel>
      ) : null}
    </Section>
  );
}

function BookChecks() {
  const t = useTranslations("Proof");
  const codeText = useCodeText();
  const dates = useDates();
  const [books, setBooks] = useState<Books | null>(null);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  async function check() {
    setBusy(true);
    setProblem(null);
    const reply = (await callApi<Books>("check_books")) as Reply<Books>;
    if (reply.code === "ok") setBooks(reply as Books);
    else setProblem(reply.code);
    setBusy(false);
  }
  const right = books?.checks.every((item) => item.ok);
  return (
    <Section title={t("booksTitle")}>
      <p className="max-w-prose text-muted-foreground">{t("booksBody")}</p>
      <Button className="justify-self-start" disabled={busy} onClick={() => void check()}>
        {busy ? t("booksRunning") : t("booksStart")}
      </Button>
      <p role="alert" className="text-destructive empty:hidden">
        {problem ? codeText(problem) : null}
      </p>
      {busy && !books ? <LoadingRows rows={7} /> : null}
      {books ? (
        <>
          <p role="status" className={right ? "text-success" : "font-semibold text-destructive"}>
            {t(right ? "booksRight" : "booksWrong", { journals: formatDigits(books.journals), time: dates.time(books.at) })}
          </p>
          <Panel className="overflow-hidden">
            <ul>
              {books.checks.map((item) => (
                <li key={item.key} className="border-b last:border-b-0">
                  <div className="flex items-start gap-3 px-4 pt-4 pb-2">
                    {item.ok ? (
                      <CircleCheck role="img" aria-label={t("checkOk")} className="mt-0.5 size-4 shrink-0 text-success" />
                    ) : (
                      <CircleX role="img" aria-label={t("checkWrong")} className="mt-0.5 size-4 shrink-0 text-destructive" />
                    )}
                    <div>
                      <h3 className="font-semibold">{t(`check_${item.key}`)}</h3>
                      <p className="text-muted-foreground">{t(`means_${item.key}`)}</p>
                      {item.problems > 0 ? <p className="text-destructive">{t("problems", { count: item.problems })}</p> : null}
                    </div>
                  </div>
                  <TwoSides
                    left={{ label: t(`left_${item.key}`), value: item.left }}
                    right={{ label: t(`right_${item.key}`), value: item.right }}
                    ok={item.ok}
                  />
                </li>
              ))}
            </ul>
          </Panel>
        </>
      ) : null}
    </Section>
  );
}

/** Two amounts that must be equal, against the center line of the slip. */
function TwoSides({ left, right, ok }: Record<"left" | "right", { label: string; value: number }> & { ok: boolean }) {
  const side = "grid min-w-0 content-between gap-1 px-4 py-3";
  return (
    <div className="relative grid grid-cols-2">
      <span aria-hidden className={cn("absolute inset-y-2 left-1/2 w-0.5 -translate-x-1/2", ok ? "bg-primary" : "translate-x-1 bg-destructive")} />
      <div className={cn(side, "justify-items-end text-right")}>
        <p className="text-xs text-muted-foreground">{left.label}</p>
        <Money value={left.value} className="font-semibold max-sm:text-xs" />
      </div>
      <div className={side}>
        <p className="text-xs text-muted-foreground">{right.label}</p>
        <Money value={right.value} className="font-semibold max-sm:text-xs" />
      </div>
    </div>
  );
}
