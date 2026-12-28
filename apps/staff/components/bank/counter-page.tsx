"use client";

import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useTranslations } from "next-intl";
import { useEffect, useRef, useState } from "react";
import { AccountField, AmountField } from "@/components/bank/inputs";
import { JournalSlip } from "@/components/bank/journal-slip";
import { useMoney, type MoneyReply } from "@/components/bank/money";
import { Details, Field, Loaded, Page, Panel, Section } from "@/components/bank/page";
import { Money, useCodeText, useDates } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { StateMessage } from "@/components/states";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import type { Cash, CounterKind, CounterReview, JournalRow } from "@/lib/bank";
import { formatRupiah } from "@/lib/money";
import type { Reply } from "@/lib/sandbox";
import { callApi } from "@/lib/supabase-browser";

const kinds = ["cash_deposit", "cash_withdrawal", "transfer"] as const satisfies CounterKind[];

/** Deposits, withdrawals, and transfers. Enter moves through every step. */
export function CounterPage() {
  const t = useTranslations("Counter");
  const nav = useTranslations("Navigation");
  const query = useBank<Cash>("cash");
  return (
    <Page title={nav("counter")} intro={t("intro")}>
      <Loaded query={query} page="counter">
        {(cash) => (
          <div className="grid grid-cols-1 items-start gap-8 xl:grid-cols-[minmax(0,34rem)_minmax(0,1fr)]">
            <Counter cash={cash} />
            <Section title={t("today")} className="print:hidden">
              <Entries entries={cash.entries} />
            </Section>
          </div>
        )}
      </Loaded>
    </Page>
  );
}

function Counter({ cash }: { cash: Cash }) {
  const t = useTranslations("Counter");
  const codeText = useCodeText();
  const params = useSearchParams();
  const { busy, send } = useMoney();
  const [kind, setKind] = useState<CounterKind>("cash_deposit");
  const [number, setNumber] = useState(params.get("account") ?? "");
  const [to, setTo] = useState("");
  const [amount, setAmount] = useState("");
  const [note, setNote] = useState("");
  const [checking, setChecking] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [review, setReview] = useState<CounterReview | null>(null);
  const [result, setResult] = useState<MoneyReply | null>(null);

  const noDrawer = cash.drawer?.status !== "open";
  const refusal = (reply: { code: string; remaining?: number; available?: number }) =>
    codeText(reply.code) +
    (reply.remaining !== undefined ? ` ${t("dailyLeft", { amount: formatRupiah(reply.remaining) })}` : "") +
    (reply.available !== undefined ? ` ${t("available")} ${formatRupiah(reply.available)}.` : "");

  async function check() {
    setChecking(true);
    setMessage(null);
    const reply = await callApi<CounterReview>("review_counter", {
      p_kind: kind,
      p_number: number,
      p_to_number: kind === "transfer" ? to : null,
      p_amount: Number(amount),
    });
    setChecking(false);
    if (reply.code === "ok") setReview(reply as CounterReview);
    else setMessage(refusal(reply as Reply));
  }

  async function confirm() {
    const reply = await send("counter", {
      p_kind: kind,
      p_number: number,
      p_to_number: kind === "transfer" ? to : null,
      p_amount: Number(amount),
      p_note: note,
    });
    if (reply.code === "ok" || reply.code === "held") {
      setResult(reply);
    } else {
      setReview(null);
      setMessage(refusal(reply));
    }
  }

  function next() {
    setNumber("");
    setTo("");
    setAmount("");
    setNote("");
    setReview(null);
    setResult(null);
  }

  if (result && review) {
    return <Done kind={kind} review={review} result={result} onNext={next} />;
  }
  if (review) {
    return <Confirm kind={kind} review={review} note={note} busy={busy} onConfirm={confirm} onBack={() => setReview(null)} />;
  }
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        void check();
      }}
      className="grid gap-4"
    >
      <fieldset className="grid grid-cols-3 gap-2">
        <legend className="mb-1">{t("kind")}</legend>
        {kinds.map((option) => (
          <label
            key={option}
            className="flex min-h-11 cursor-pointer items-center justify-center rounded-md border border-input bg-surface px-2 text-center has-checked:border-primary has-checked:bg-primary-subtle has-checked:font-semibold has-checked:text-primary has-focus-visible:outline-2 has-focus-visible:outline-offset-2 has-focus-visible:outline-ring"
          >
            <input
              type="radio"
              name="kind"
              className="sr-only"
              checked={kind === option}
              onChange={() => {
                setKind(option);
                setMessage(null);
              }}
            />
            {t(option)}
          </label>
        ))}
      </fieldset>
      {noDrawer && kind !== "transfer" ? (
        <StateMessage
          kind="empty"
          title={codeText(cash.drawer ? "drawer_counting" : "no_drawer")}
          body={t("needsDrawer")}
          action={
            <Button variant="outline" asChild>
              <Link href="/cash">{t("goToCash")}</Link>
            </Button>
          }
        />
      ) : null}
      <AccountField
        id="account"
        label={kind === "transfer" ? t("fromAccount") : t("account")}
        value={number}
        onChange={setNumber}
        showBalance={kind !== "cash_deposit"}
        autoFocus
      />
      {kind === "transfer" ? <AccountField id="to" label={t("toAccount")} value={to} onChange={setTo} /> : null}
      <AmountField id="amount" label={t("amount")} value={amount} onChange={setAmount} hint={t("approvalHint", { amount: formatRupiah(cash.approvalFrom) })} />
      {kind === "transfer" ? (
        <Field id="note" label={t("note")}>
          <Input id="note" maxLength={100} value={note} onChange={(event) => setNote(event.target.value)} />
        </Field>
      ) : null}
      <p role="alert" className="text-destructive empty:hidden">
        {message}
      </p>
      <Button type="submit" className="justify-self-start max-sm:w-full" disabled={checking || busy}>
        {checking ? t("checking") : t("check")}
      </Button>
    </form>
  );
}

/** Focus moves to the main button, so Enter goes on. */
function useMainButton() {
  const ref = useRef<HTMLButtonElement>(null);
  useEffect(() => ref.current?.focus(), []);
  return ref;
}

function Confirm({
  kind,
  review,
  note,
  busy,
  onConfirm,
  onBack,
}: {
  kind: CounterKind;
  review: CounterReview;
  note: string;
  busy: boolean;
  onConfirm: () => Promise<void>;
  onBack: () => void;
}) {
  const t = useTranslations("Counter");
  const button = useMainButton();
  const amount = formatRupiah(review.amount);
  const account = ({ name, number }: { name: string; number: string }) => (
    <>
      <span className="font-semibold">{name}</span>
      <span className="block text-xs text-muted-foreground tabular-nums">Bank Imbang {number}</span>
    </>
  );
  return (
    <Panel>
      <div className="grid gap-1 border-b p-4">
        <h2 className="text-base font-semibold">{t(kind)}</h2>
        <Money value={review.amount} className="text-xl font-bold" />
      </div>
      <div className="border-b p-4">
        <Details
          rows={[
            [kind === "transfer" ? t("fromAccount") : t("account"), account(review.account)],
            [t("toAccount"), review.to ? account(review.to) : null],
            [t("note"), note.trim()],
            [t("fee"), review.fee === 0 ? t("free") : <Money key="fee" value={review.fee} />],
            [t("total"), <Money key="total" value={review.total} className="font-semibold" />],
            [t("arrives"), review.review ? t("afterApproval") : t("now")],
          ]}
        />
      </div>
      <div className="grid gap-3 p-4">
        {review.review ? (
          <p className="rounded-md bg-waiting-subtle p-3 text-waiting">
            {t(kind === "cash_deposit" ? "reviewDeposit" : "reviewHold")}
          </p>
        ) : null}
        <div className="flex flex-wrap gap-2">
          <Button ref={button} className="max-sm:grow" disabled={busy} onClick={() => void onConfirm()}>
            {busy ? t("sending", { amount }) : review.review ? t("ask", { amount }) : t(`do_${kind}`, { amount })}
          </Button>
          <Button variant="outline" disabled={busy} onClick={onBack}>
            {t("change")}
          </Button>
        </div>
      </div>
    </Panel>
  );
}

function Done({
  kind,
  review,
  result,
  onNext,
}: {
  kind: CounterKind;
  review: CounterReview;
  result: MoneyReply;
  onNext: () => void;
}) {
  const t = useTranslations("Counter");
  const button = useMainButton();
  const held = result.code === "held";
  return (
    <div className="grid grid-cols-1 gap-4">
      <div role="status" className={held ? "rounded-md bg-waiting-subtle p-4 text-waiting" : "rounded-md bg-success-subtle p-4 text-success print:hidden"}>
        <p className="font-semibold">{t(held ? "heldTitle" : "doneTitle")}</p>
        <p>
          {held
            ? t(kind === "cash_deposit" ? "heldDeposit" : "heldBody", { amount: formatRupiah(review.amount) })
            : t(`done_${kind}`, { amount: formatRupiah(review.amount), name: (review.to ?? review.account).name })}
        </p>
      </div>
      <div className="flex flex-wrap gap-2 print:hidden">
        <Button ref={button} onClick={onNext}>
          {t("next")}
        </Button>
        {held ? (
          <Button variant="outline" asChild>
            <Link href="/approvals">{t("seeRequest")}</Link>
          </Button>
        ) : null}
      </div>
      {result.journalId ? <JournalSlip id={String(result.journalId)} compact /> : null}
    </div>
  );
}

/** Journals as rows that open their slip. */
export function Entries({ entries }: { entries: JournalRow[] }) {
  const t = useTranslations("Counter");
  const names = useTranslations("JournalKinds");
  const dates = useDates();
  if (entries.length === 0) return <p className="text-muted-foreground">{t("noEntries")}</p>;
  return (
    <Panel className="overflow-hidden">
      <ul>
        {entries.map((entry) => (
          <li key={entry.id} className="border-b last:border-b-0">
            <Link
              href={`/journals/${entry.id}`}
              className="flex min-h-14 items-center justify-between gap-3 px-4 py-2 -outline-offset-2 transition-colors hover:bg-primary-subtle"
            >
              <span className="grid min-w-0">
                <span className="truncate font-semibold">{entry.party ?? names(entry.kind)}</span>
                <span className="text-xs text-muted-foreground tabular-nums">
                  {entry.party ? `${names(entry.kind)}, ` : null}
                  {dates.time(entry.at)}
                </span>
              </span>
              <span className="grid shrink-0 justify-items-end gap-1">
                <Money value={entry.total} />
                {entry.status === "reversed" ? <StatusLabel status="reversed" /> : null}
              </span>
            </Link>
          </li>
        ))}
      </ul>
    </Panel>
  );
}
