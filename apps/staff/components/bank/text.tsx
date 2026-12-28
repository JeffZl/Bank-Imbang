"use client";

import { useFormatter, useTranslations } from "next-intl";
import { useCallback } from "react";
import type { BankRequest, JournalLine, PersonRef, Product } from "@/lib/bank";
import { formatRupiah, type Rupiah } from "@/lib/money";

/** Turns a refusal code into a sentence that says what to do and whether money moved. */
export function useCodeText() {
  const t = useTranslations("Codes");
  return useCallback((code: string) => t(t.has(code as "failed") ? (code as "failed") : "failed"), [t]);
}

/** Dates and times, always in Jakarta. */
export function useDates() {
  const format = useFormatter();
  return {
    time: (at: string) => format.dateTime(new Date(at), { hour: "2-digit", minute: "2-digit" }),
    dateTime: (at: string) => format.dateTime(new Date(at), { dateStyle: "medium", timeStyle: "short" }),
    // A plain date: noon in Jakarta keeps it on the same day everywhere.
    date: (date: string) => format.dateTime(new Date(`${date}T12:00:00+07:00`), { dateStyle: "medium" }),
  };
}

export function usePersonText() {
  const roles = useTranslations("Roles");
  const t = useTranslations("People");
  return (person: PersonRef) =>
    person.kind === "system" ? t("system") : person.kind === "staff" ? `${person.name}, ${roles(person.role)}` : person.name;
}

export function useProductText() {
  const t = useTranslations("Products");
  return (product: Product) => t(product);
}

/** The name of a request, whom it is about, and why it needs a supervisor. */
export function useRequestText() {
  const t = useTranslations("Requests");
  return (request: BankRequest) => {
    const { kind, data } = request;
    const person = "name" in request.requestedBy ? request.requestedBy.name : "";
    return {
      title: kind === "vault_transfer" ? t(`vault_${data.direction ?? "open"}`)
        : kind === "transfer" && request.transferKind && request.transferKind !== "internal" ? t("transfer_out") : t(kind),
      subject: request.from?.name ?? request.account?.name ?? request.target?.reference ?? person,
      why: t(
        kind === "reversal" ? "whyReversal" : kind === "vault_transfer" ? "whyVault" : kind === "drawer_close" ? "whyDrawer"
          : kind === "unfreeze" ? "whyUnfreeze" : kind === "close_account" ? "whyClosing"
          : kind === "loan_payout" ? "whyPayout" : kind === "loan_write_off" ? "whyWriteOff"
          : request.transferKind === "high_value" ? "whyHighValue" : "whyAmount",
      ),
    };
  };
}

export function useLineText() {
  const gl = useTranslations("Gl");
  return (line: Pick<JournalLine, "key" | "name">) => line.name ?? gl(line.key);
}

export function Money({ value, sign, className = "" }: { value: Rupiah; sign?: "in" | "out"; className?: string }) {
  return (
    <span className={`money ${sign === "in" ? "text-success" : ""} ${className}`}>
      {sign ? (sign === "in" ? "+" : "-") : null}
      {formatRupiah(value)}
    </span>
  );
}
