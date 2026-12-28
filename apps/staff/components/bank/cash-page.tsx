"use client";

import Link from "next/link";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { Entries } from "@/components/bank/counter-page";
import { AmountField } from "@/components/bank/inputs";
import { useMoney } from "@/components/bank/money";
import { Details, Loaded, Page, Panel, Section } from "@/components/bank/page";
import { RequestList } from "@/components/bank/requests";
import { Money, useCodeText, useDates } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import type { Cash, Drawer } from "@/lib/bank";
import { formatDigits, formatRupiah } from "@/lib/money";
import { callApi } from "@/lib/supabase-browser";

/** A teller's own drawer, or the vault and every drawer for a supervisor. */
export function CashPage() {
  const t = useTranslations("Cash");
  const nav = useTranslations("Navigation");
  const query = useBank<Cash>("cash");
  return (
    <Page title={nav("cash")}>
      <Loaded query={query} page="cash">
        {(cash) => (
          <div className="grid grid-cols-1 items-start gap-8 xl:grid-cols-2">
            <div className="grid grid-cols-1 gap-8">
              {cash.vault !== undefined ? (
                <Section title={t("vault")}>
                  <Panel className="grid gap-1 p-4">
                    <Money value={cash.vault} className="text-xl font-bold" />
                    <p className="text-muted-foreground">{t("vaultBody")}</p>
                  </Panel>
                </Section>
              ) : (
                <MyDrawer cash={cash} />
              )}
              {cash.waiting.length > 0 ? (
                <Section title={t("waiting")}>
                  <Panel className="overflow-hidden">
                    <RequestList requests={cash.waiting} />
                  </Panel>
                </Section>
              ) : null}
              <Section title={t(cash.vault !== undefined ? "drawers" : "myDrawers")}>
                <Drawers drawers={cash.drawers} withTeller={cash.vault !== undefined} />
              </Section>
            </div>
            {cash.role === "teller" ? (
              <Section title={t("entries")}>
                <Entries entries={cash.entries} />
              </Section>
            ) : null}
          </div>
        )}
      </Loaded>
    </Page>
  );
}

function MyDrawer({ cash }: { cash: Cash }) {
  const t = useTranslations("Cash");
  const dates = useDates();
  const [task, setTask] = useState<"top_up" | "return" | "count" | null>(null);
  const { drawer } = cash;
  const opening = cash.waiting.some((request) => request.data.direction === "open");
  if (!drawer) {
    return (
      <Section title={t("drawer")}>
        <Panel className="grid gap-4 p-4">
          <p>{opening ? t("openWaiting") : t("noDrawer")}</p>
          {opening ? null : <VaultForm direction="open" onDone={() => setTask(null)} />}
        </Panel>
      </Section>
    );
  }
  return (
    <Section title={t("drawer")} action={<StatusLabel status={drawer.status} />}>
      <Panel>
        <div className="grid gap-1 border-b p-4">
          <p className="text-xs text-muted-foreground">{t("shouldHold")}</p>
          <Money value={drawer.cash} className="text-xl font-bold" />
          <p className="text-muted-foreground">
            {t("since", { time: dates.time(drawer.openedAt), count: drawer.entries })}
          </p>
        </div>
        <div className="grid gap-4 p-4">
          {drawer.status === "counting" ? (
            <p className="rounded-md bg-waiting-subtle p-3 text-waiting">{t("countingBody")}</p>
          ) : task === "count" ? (
            <CountForm onDone={() => setTask(null)} />
          ) : task ? (
            <VaultForm key={task} direction={task} onDone={() => setTask(null)} />
          ) : (
            <div className="flex flex-wrap gap-2">
              <Button onClick={() => setTask("count")}>{t("closeDrawer")}</Button>
              <Button variant="outline" onClick={() => setTask("top_up")}>
                {t("top_up")}
              </Button>
              <Button variant="outline" onClick={() => setTask("return")}>
                {t("return")}
              </Button>
            </div>
          )}
        </div>
      </Panel>
    </Section>
  );
}

/** Asks the supervisor to move cash between the vault and this drawer. */
function VaultForm({ direction, onDone }: { direction: "open" | "top_up" | "return"; onDone: () => void }) {
  const t = useTranslations("Cash");
  const codeText = useCodeText();
  const { busy, send } = useMoney();
  const [amount, setAmount] = useState("");
  const [message, setMessage] = useState<string | null>(null);
  return (
    <form
      className="grid gap-3"
      onSubmit={(event) => {
        event.preventDefault();
        void send("request_vault_transfer", { p_direction: direction, p_amount: Number(amount) }).then((reply) => {
          if (reply.code === "held") onDone();
          else setMessage(codeText(reply.code));
        });
      }}
    >
      <AmountField id="vault-amount" label={t(`amount_${direction}`)} value={amount} onChange={setAmount} error={message} hint={t("supervisorDecides")} />
      <div className="flex flex-wrap gap-2">
        <Button type="submit" disabled={busy || amount === ""}>
          {amount === "" ? t("ask") : t("askAmount", { amount: formatRupiah(BigInt(amount)) })}
        </Button>
        {direction === "open" ? null : (
          <Button variant="outline" disabled={busy} onClick={onDone}>
            {t("cancel")}
          </Button>
        )}
      </div>
    </form>
  );
}

const values = [100_000, 50_000, 20_000, 10_000, 5_000, 2_000, 1_000, 500, 200, 100];
type Review = { expected: number; counted: number; difference: number };

/** The closing count. The server compares it with the drawer's entries. */
function CountForm({ onDone }: { onDone: () => void }) {
  const t = useTranslations("Cash");
  const codeText = useCodeText();
  const { busy, send } = useMoney();
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [review, setReview] = useState<Review | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [checking, setChecking] = useState(false);
  const counted = Object.fromEntries(
    Object.entries(notes).filter(([, count]) => count !== "").map(([value, count]) => [value, Number(count)]),
  );

  async function check() {
    setChecking(true);
    setMessage(null);
    const reply = await callApi<Review>("review_count", { p_notes: counted });
    setChecking(false);
    if (reply.code === "ok") setReview(reply as Review);
    else setMessage(codeText(reply.code));
  }
  async function close() {
    const reply = await send("close_drawer", { p_notes: counted });
    if (reply.code === "ok" || reply.code === "held") onDone();
    else {
      setReview(null);
      setMessage(codeText(reply.code));
    }
  }

  if (review) {
    const { difference } = review;
    return (
      <div className="grid gap-4">
        <Details
          rows={[
            [t("expected"), <Money key="e" value={review.expected} />],
            [t("counted"), <Money key="c" value={review.counted} />],
            [
              difference === 0 ? t("difference") : difference < 0 ? t("shortage") : t("overage"),
              <Money key="d" value={Math.abs(difference)} className="font-semibold" />,
            ],
          ]}
        />
        <p className={difference === 0 ? "rounded-md bg-success-subtle p-3 text-success" : "rounded-md bg-waiting-subtle p-3 text-waiting"}>
          {t(difference === 0 ? "matches" : "differs")}
        </p>
        <div className="flex flex-wrap gap-2">
          <Button autoFocus disabled={busy} onClick={() => void close()}>
            {t(difference === 0 ? "closeNow" : "askClose")}
          </Button>
          <Button variant="outline" disabled={busy} onClick={() => setReview(null)}>
            {t("countAgain")}
          </Button>
        </div>
      </div>
    );
  }
  return (
    <form
      className="grid gap-4"
      onSubmit={(event) => {
        event.preventDefault();
        void check();
      }}
    >
      <p className="text-muted-foreground">{t("countBody")}</p>
      <div className="grid gap-x-6 gap-y-2 sm:grid-cols-2">
        {values.map((value, i) => (
          <div key={value} className="grid grid-cols-[minmax(0,1fr)_6rem] items-center gap-3">
            <label htmlFor={`note-${value}`} className="money text-right">
              {formatRupiah(value)}
            </label>
            <Input
              id={`note-${value}`}
              className="text-right tabular-nums"
              inputMode="numeric"
              autoComplete="off"
              autoFocus={i === 0}
              placeholder="0"
              value={notes[value] ?? ""}
              onChange={(event) => setNotes({ ...notes, [value]: event.target.value.replace(/\D/g, "").slice(0, 6) })}
            />
          </div>
        ))}
      </div>
      <p role="alert" className="text-destructive empty:hidden">
        {message}
      </p>
      <div className="flex flex-wrap gap-2">
        <Button type="submit" disabled={checking}>
          {checking ? t("checking") : t("checkCount")}
        </Button>
        <Button variant="outline" onClick={onDone}>
          {t("cancel")}
        </Button>
      </div>
    </form>
  );
}

function Drawers({ drawers, withTeller }: { drawers: Drawer[]; withTeller: boolean }) {
  const t = useTranslations("Cash");
  const dates = useDates();
  if (drawers.length === 0) return <p className="text-muted-foreground">{t("noDrawers")}</p>;
  return (
    <Panel className="overflow-hidden">
      <Table>
        <TableHeader>
          <TableRow>
            <TableHead className="pl-4">{t("day")}</TableHead>
            <TableHead className="text-right">{t("cash")}</TableHead>
            <TableHead className="text-right max-sm:hidden">{t("difference")}</TableHead>
            <TableHead className="pr-4 max-sm:hidden">{t("status")}</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {drawers.map((drawer) => {
            const difference = drawer.count && drawer.count.status !== "refused" ? drawer.count.difference : null;
            const shown = difference === null ? "–" : `${difference > 0 ? "+" : ""}${formatDigits(difference)}`;
            return (
              <TableRow key={drawer.id}>
                <TableCell className="pl-4">
                  {dates.date(drawer.date)}
                  {withTeller && "name" in drawer.teller ? (
                    <span className="block text-xs text-muted-foreground">{drawer.teller.name}</span>
                  ) : null}
                  <span className="mt-1 block sm:hidden">
                    <StatusLabel status={drawer.status} />
                  </span>
                </TableCell>
                <TableCell className="money text-right">
                  {formatDigits(drawer.status === "closed" ? (drawer.count?.counted ?? 0) : drawer.cash)}
                  {difference ? <span className="block text-xs text-waiting sm:hidden">{shown}</span> : null}
                </TableCell>
                <TableCell className={`money text-right max-sm:hidden ${difference ? "text-waiting" : "text-muted-foreground"}`}>
                  {shown}
                </TableCell>
                <TableCell className="pr-4 max-sm:hidden">
                  <StatusLabel status={drawer.status} />
                </TableCell>
              </TableRow>
            );
          })}
        </TableBody>
      </Table>
    </Panel>
  );
}

export function CounterLink({ number, children }: { number: string; children: React.ReactNode }) {
  return (
    <Button variant="outline" asChild>
      <Link href={`/counter?account=${number}`}>{children}</Link>
    </Button>
  );
}
