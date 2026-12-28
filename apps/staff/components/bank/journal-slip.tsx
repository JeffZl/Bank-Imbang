"use client";

import { Printer } from "lucide-react";
import Link from "next/link";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { useMoney } from "@/components/bank/money";
import { Details, Field, Loaded, Panel } from "@/components/bank/page";
import { useCodeText, useDates, useLineText, usePersonText } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { Slip } from "@/components/slip";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import type { Journal, JournalLine } from "@/lib/bank";

/** The two-sided slip of one journal, with who made it and what can be done. */
export function JournalSlip({ id, compact = false }: { id: string; compact?: boolean }) {
  const query = useBank<Journal>("journal", { p_id: id });
  return (
    <Loaded query={query} page="journal" rows={3}>
      {(journal) => <JournalCard journal={journal} compact={compact} />}
    </Loaded>
  );
}

function JournalCard({ journal, compact }: { journal: Journal; compact: boolean }) {
  const t = useTranslations("Journal");
  const kinds = useTranslations("JournalKinds");
  const app = useTranslations("App");
  const dates = useDates();
  const person = usePersonText();
  const lineText = useLineText();
  const entry = (line: JournalLine) => ({
    id: String(line.id),
    account: lineText(line),
    code: line.number ? `${line.code} / ${line.number}` : line.code,
    amount: line.amount,
  });
  const link = (to: { id: number; reference: string } | null) =>
    to ? (
      <Link href={`/journals/${to.id}`} className="text-primary underline underline-offset-4 max-md:inline-flex max-md:min-h-11 max-md:items-center">
        {to.reference}
      </Link>
    ) : null;
  return (
    <div className="grid grid-cols-1 gap-4">
      <p className="hidden text-base font-bold print:block">
        {app("name")} {app("simulation")}
      </p>
      <Slip
        slip={{
          title: kinds(journal.kind),
          reference: journal.reference,
          postedAt: dates.dateTime(journal.at),
          status: journal.status,
          debit: journal.debit.map(entry),
          credit: journal.credit.map(entry),
          totalDebit: journal.totalDebit,
          totalCredit: journal.totalCredit,
        }}
      />
      <Panel className="p-4">
        <Details
          rows={[
            [t("businessDate"), dates.date(journal.date)],
            [t("createdBy"), person(journal.by)],
            [t("approvedBy"), journal.approvedBy ? person(journal.approvedBy) : null],
            [t("note"), journal.note],
            [
              t("otherBank"),
              journal.clearing ? (
                <span className="inline-flex flex-wrap items-center justify-end gap-2">
                  {journal.clearing.bank}
                  <StatusLabel status={journal.clearing.status} />
                </span>
              ) : null,
            ],
            [t("clearingSent"), link(journal.clearing?.sent ?? null)],
            [t("clearingClosed"), link(journal.clearing?.closed ?? null)],
            [t("reversalOf"), link(journal.reversalOf)],
            [t("reversedBy"), link(journal.reversedBy)],
          ]}
        />
      </Panel>
      <div className="flex flex-wrap gap-2 print:hidden">
        <Button variant="outline" onClick={() => window.print()}>
          <Printer aria-hidden />
          {t("print")}
        </Button>
        {compact ? (
          <Button variant="ghost" asChild>
            <Link href={`/journals/${journal.id}`}>{t("open")}</Link>
          </Button>
        ) : null}
      </div>
      {journal.reversal && !compact ? <RequestReversal journal={journal} state={journal.reversal} /> : null}
    </div>
  );
}

/** Finance asks for a reversal; a supervisor decides. */
function RequestReversal({ journal, state }: { journal: Journal; state: string }) {
  const t = useTranslations("Journal");
  const codeText = useCodeText();
  const { busy, send } = useMoney();
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState("");
  const [refusal, setRefusal] = useState<string | null>(null);

  if (state !== "ok") {
    return state === "not_reversible" ? null : (
      <p className="text-muted-foreground print:hidden">{t(state === "already_requested" ? "reversalWaiting" : state === "drawer_closed" ? "drawerClosed" : "alreadyReversed")}</p>
    );
  }
  if (!open) {
    return (
      <div className="print:hidden">
        <Button variant="outline" onClick={() => setOpen(true)}>
          {t("askReversal")}
        </Button>
      </div>
    );
  }
  return (
    <form
      className="grid gap-3 rounded-md border bg-surface p-4 print:hidden"
      onSubmit={(event) => {
        event.preventDefault();
        void send("request_reversal", { p_journal: journal.id, p_reason: reason }).then((reply) => {
          if (reply.code === "held") setOpen(false);
          else setRefusal(codeText(reply.code));
        });
      }}
    >
      <p className="max-w-prose">{t("reversalExplained")}</p>
      <Field id="reversal-reason" label={t("reversalReason")} hint={t("recorded")} error={refusal}>
        <Input
          id="reversal-reason"
          aria-describedby="reversal-reason-hint"
          autoFocus
          required
          maxLength={200}
          value={reason}
          onChange={(event) => setReason(event.target.value)}
        />
      </Field>
      <div className="flex flex-wrap gap-2">
        <Button type="submit" disabled={busy || reason.trim() === ""}>
          {t("sendReversal")}
        </Button>
        <Button variant="outline" onClick={() => setOpen(false)}>
          {t("cancel")}
        </Button>
      </div>
    </form>
  );
}
