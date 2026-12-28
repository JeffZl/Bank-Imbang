"use client";

import { useTranslations } from "next-intl";
import { Field } from "@/components/bank/page";
import { Money, useCodeText } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { Input } from "@/components/ui/input";
import type { AccountRef } from "@/lib/bank";
import { formatDigits } from "@/lib/money";
import { cn } from "@/lib/utils";

/** An amount as digits only, shown with dots while typing. */
export function AmountField({
  id,
  label,
  value,
  onChange,
  error,
  hint,
}: {
  id: string;
  label: string;
  value: string;
  onChange: (digits: string) => void;
  error?: string | null;
  hint?: React.ReactNode;
}) {
  return (
    <Field id={id} label={label} error={error} hint={hint}>
      <div className="relative">
        <span aria-hidden className="absolute inset-y-0 left-3 flex items-center text-muted-foreground">
          Rp
        </span>
        <Input
          id={id}
          className="money pl-9 text-right font-semibold"
          inputMode="numeric"
          autoComplete="off"
          required
          aria-invalid={Boolean(error)}
          aria-describedby={`${id}-hint`}
          value={value === "" ? "" : formatDigits(BigInt(value))}
          onChange={(event) => onChange(event.target.value.replace(/\D/g, "").replace(/^0+/, "").slice(0, 13))}
        />
      </div>
    </Field>
  );
}

const complete = (number: string) => number.length === 10;

/** An account number, with its owner shown as soon as the number is complete. */
export function AccountField({
  id,
  label,
  value,
  onChange,
  showBalance = false,
  autoFocus,
}: {
  id: string;
  label: string;
  value: string;
  onChange: (number: string) => void;
  showBalance?: boolean;
  autoFocus?: boolean;
}) {
  const t = useTranslations("Counter");
  const codeText = useCodeText();
  const query = useBank<{ account: AccountRef }>("find_account", { p_number: value }, { enabled: complete(value) });
  const found = complete(value) ? query.data : undefined;
  const account = found && "account" in found ? found.account : null;
  const error = found && found.code !== "ok" ? codeText(found.code) : complete(value) && query.isError ? codeText("failed") : null;
  return (
    <Field
      id={id}
      label={label}
      error={error}
      hint={
        <span role="status" className={cn(account && "text-sm font-semibold text-foreground")}>
          {account ? (
            <>
              {account.name}
              {showBalance ? (
                <span className="block text-xs font-normal text-muted-foreground">
                  {t("available")} <Money value={account.available} />
                </span>
              ) : null}
            </>
          ) : complete(value) ? (
            t("searching")
          ) : (
            t("accountHint")
          )}
        </span>
      }
    >
      <Input
        id={id}
        className="tabular-nums"
        inputMode="numeric"
        autoComplete="off"
        required
        autoFocus={autoFocus}
        aria-invalid={Boolean(error)}
        aria-describedby={`${id}-hint`}
        value={value}
        onChange={(event) => onChange(event.target.value.replace(/\D/g, "").slice(0, 10))}
      />
    </Field>
  );
}
