"use client";

import { ArrowDown, ChevronRight } from "lucide-react";
import Link from "next/link";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { useMoney } from "@/components/bank/money";
import { loanHref, useApplicationRows } from "@/components/bank/loans-page";
import { Details, Field, Panel } from "@/components/bank/page";
import { Money, useCodeText, useDates, usePersonText, useProductText, useRequestText } from "@/components/bank/text";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import type { AccountRef, BankRequest, OtherParty } from "@/lib/bank";
import { formatRupiah } from "@/lib/money";
import { cn } from "@/lib/utils";

/** Requests as rows. Each opens on the approvals page. */
export function RequestList({ requests, selected, done = false }: { requests: BankRequest[]; selected?: number; done?: boolean }) {
  const text = useRequestText();
  const dates = useDates();
  return (
    <ul>
      {requests.map((request) => {
        const { title, subject } = text(request);
        return (
          <li key={request.id} className="border-b last:border-b-0">
            <Link
              href={`/approvals?${done ? "view=done&" : ""}id=${request.id}`}
              scroll={false}
              aria-current={request.id === selected ? "true" : undefined}
              className="flex min-h-14 items-center gap-3 px-4 py-2 -outline-offset-2 transition-colors hover:bg-primary-subtle aria-[current=true]:bg-primary-subtle"
            >
              <span className="grid min-w-0 grow">
                <span className="truncate font-semibold">{subject}</span>
                <span className="text-xs text-muted-foreground">
                  {title}
                  <br />
                  {dates.dateTime(request.requestedAt)}
                </span>
              </span>
              <span className="grid shrink-0 justify-items-end gap-1">
                {request.kind === "unfreeze" ? null : <Money value={request.amount} className="font-semibold" />}
                {request.status === "pending" ? null : <StatusLabel status={request.status} />}
              </span>
              <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
            </Link>
          </li>
        );
      })}
    </ul>
  );
}

function AccountLine({ label, account }: { label: string; account: AccountRef }) {
  const t = useTranslations("Requests");
  const product = useProductText();
  return (
    <div className="grid grid-cols-[minmax(0,1fr)_auto] items-start gap-4">
      <div>
        <p className="text-xs text-muted-foreground">{label}</p>
        <Link href={`/customers/${account.customerId}`} className="block font-semibold underline-offset-4 hover:underline max-md:min-h-11">
          {account.name}
          <span className="block text-xs font-normal text-muted-foreground tabular-nums">
            {product(account.product)} {account.number}
          </span>
        </Link>
      </div>
      <div className="grid justify-items-end gap-1">
        {account.status === "active" ? (
          <p className="text-right text-xs text-muted-foreground">
            {t("availableNow")}
            <br />
            <Money value={account.available} className="text-sm text-foreground" />
          </p>
        ) : (
          <StatusLabel status={account.status} />
        )}
      </div>
    </div>
  );
}

/** A recipient at another bank has no page here. */
function OtherLine({ label, party }: { label: string; party: OtherParty }) {
  return (
    <div>
      <p className="text-xs text-muted-foreground">{label}</p>
      <p className="font-semibold">{party.name}</p>
      <p className="text-xs text-muted-foreground tabular-nums">
        {party.bank} {party.number}
      </p>
    </div>
  );
}

/** One request with everything needed to decide it. */
export function RequestDetail({ request, canDecide }: { request: BankRequest; canDecide: boolean }) {
  const t = useTranslations("Requests");
  const text = useRequestText();
  const dates = useDates();
  const person = usePersonText();
  const codeText = useCodeText();
  const methods = useTranslations("Transfers");
  const { title, why } = text(request);
  const loanText = useTranslations("Loans");
  const applicationRows = useApplicationRows();
  const { from, to, account, data, transferKind, application, loan } = request;
  const elsewhere = transferKind && transferKind !== "internal";
  const source = from ?? account;
  return (
    <Panel>
      <div className="grid gap-1 border-b p-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h2 className="text-base font-semibold">{title}</h2>
          <StatusLabel status={request.status} />
        </div>
        {request.kind === "unfreeze" ? null : <Money value={request.amount} className="text-xl font-bold" />}
        <p className="text-muted-foreground">{why}</p>
      </div>
      {source || to ? (
        <div className="grid gap-3 border-b p-4">
          {source ? <AccountLine label={t(from ? "from" : "account")} account={source} /> : null}
          {source && to ? <ArrowDown aria-hidden className="size-4 text-primary" /> : null}
          {to ? "bank" in to ? <OtherLine label={t("to")} party={to} /> : <AccountLine label={t("to")} account={to} /> : null}
        </div>
      ) : null}
      <div className="border-b p-4">
        <Details
          rows={[
            [t("method"), elsewhere ? methods(transferKind) : null],
            [t("fee"), elsewhere && request.fee ? <Money value={request.fee} /> : null],
            ...(application ? applicationRows(application) : []),
            [loanText("note"), application?.note],
            [loanText("loan"), loan ? (
              <Link href={loanHref(loan)} className="text-primary underline underline-offset-4 max-md:inline-flex max-md:min-h-11 max-md:items-center">
                {loanText("paidOf", { paid: loan.paid, months: loan.months })}
              </Link>
            ) : null],
            [loanText("daysLate"), loan && loan.daysLate > 0 ? loanText("late", { days: loan.daysLate }) : null],
            [t("note"), request.note],
            [t(request.kind === "reversal" ? "reversalReason" : "requestReason"), data.reason],
            [
              t("journal"),
              request.target ? (
                <Link href={`/journals/${request.target.id}`} className="text-primary underline underline-offset-4 max-md:inline-flex max-md:min-h-11 max-md:items-center">
                  {request.target.reference}
                </Link>
              ) : null,
            ],
            [t("expected"), data.expected === undefined ? null : <Money value={data.expected} />],
            [t("counted"), data.counted === undefined ? null : <Money value={data.counted} />],
            [t("requestedBy"), person(request.requestedBy)],
            [t("requestedAt"), dates.dateTime(request.requestedAt)],
            [t("expiresAt"), request.expiresAt ? dates.dateTime(request.expiresAt) : null],
            [t("decidedBy"), request.decidedBy ? person(request.decidedBy) : null],
            [t("decidedAt"), request.decidedAt ? dates.dateTime(request.decidedAt) : null],
            [
              t(request.status === "failed" ? "failedBecause" : "decisionReason"),
              request.reason && request.status === "failed" ? codeText(request.reason) : request.reason,
            ],
          ]}
        />
      </div>
      {request.status === "pending" ? (
        canDecide ? (
          <Decision key={request.id} request={request} />
        ) : (
          <p className="p-4 text-muted-foreground">{t("waitingForSupervisor")}</p>
        )
      ) : request.journalId ? (
        <div className="p-4">
          <Button asChild>
            <Link href={`/journals/${request.journalId}`}>{t("openSlip")}</Link>
          </Button>
        </div>
      ) : null}
    </Panel>
  );
}

function Decision({ request }: { request: BankRequest }) {
  const t = useTranslations("Requests");
  const codeText = useCodeText();
  const { busy, decide } = useMoney();
  const amount = formatRupiah(request.amount);
  // Opening a frozen account moves no money, so its buttons name no amount.
  const approve =
    request.kind === "unfreeze"
      ? { idle: t("approveUnfreeze"), busy: t("approvingUnfreeze") }
      : request.kind === "close_account"
        ? { idle: t("approveClosing"), busy: t("approvingClosing") }
        : { idle: t("approve", { amount }), busy: t("approving", { amount }) };
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState("");
  const [message, setMessage] = useState<string | null>(null);
  const [sending, setSending] = useState(false);

  async function send(approve: boolean) {
    setSending(true);
    setMessage(null);
    const reply = await decide("decide_request", { p_id: request.id, p_approve: approve, p_reason: approve ? null : reason });
    setSending(false);
    // The page loads the request again and shows its new status.
    if (reply.code !== "ok") setMessage(codeText(reply.code));
  }

  return (
    <div className="grid gap-3 p-4">
      {rejecting ? (
        <form
          className="grid gap-3"
          onSubmit={(event) => {
            event.preventDefault();
            void send(false);
          }}
        >
          <Field id="reject-reason" label={t("rejectReason")} hint={t("rejectHint")}>
            <Input
              id="reject-reason"
              aria-describedby="reject-reason-hint"
              autoFocus
              required
              maxLength={200}
              value={reason}
              onChange={(event) => setReason(event.target.value)}
            />
          </Field>
          <div className="flex flex-wrap gap-2">
            <Button type="submit" variant="destructive" disabled={busy || reason.trim() === ""}>
              {sending ? t("rejecting") : request.kind === "unfreeze" ? t("reject") : t("rejectAmount", { amount })}
            </Button>
            <Button variant="outline" disabled={busy} onClick={() => setRejecting(false)}>
              {t("back")}
            </Button>
          </div>
        </form>
      ) : (
        <div className="flex flex-wrap gap-2">
          <Button className={cn("max-sm:grow")} disabled={busy} onClick={() => void send(true)}>
            {sending ? approve.busy : approve.idle}
          </Button>
          <Button variant="outline" disabled={busy} onClick={() => setRejecting(true)}>
            {t("reject")}
          </Button>
        </div>
      )}
      <p role="status" className="text-destructive empty:hidden">
        {message}
      </p>
    </div>
  );
}
