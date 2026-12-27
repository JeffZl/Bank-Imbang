import { useTranslations } from "next-intl";
import { useId } from "react";
import { StatusLabel, type Status } from "@/components/status-label";
import { formatDigits, type Rupiah } from "@/lib/money";
import { cn } from "@/lib/utils";

export type SlipEntry = { id: string; account: string; code: string; amount: Rupiah };

export type SlipData = {
  title: string;
  reference: string;
  postedAt: string;
  status: Status;
  debit: SlipEntry[];
  credit: SlipEntry[];
  /** Totals come from the server. The slip compares them but never adds them up. */
  totalDebit: Rupiah;
  totalCredit: Rupiah;
};

/**
 * The staff slip: debit on the left, credit on the right, both amount columns
 * against one center line. If the totals differ, the line breaks.
 */
export function Slip({ slip }: { slip: SlipData }) {
  const t = useTranslations("Slip");
  const titleId = useId();
  const balanced = slip.totalDebit === slip.totalCredit;
  return (
    <article
      aria-labelledby={titleId}
      data-balanced={balanced}
      className="@container rounded-md border bg-surface"
    >
      <header className="flex flex-wrap items-start justify-between gap-x-4 gap-y-2 px-4 pt-3 pb-4">
        <div className="min-w-0">
          <h3 id={titleId} className="text-base font-semibold">
            {slip.title}
          </h3>
          <p className="text-xs text-muted-foreground tabular-nums">
            {slip.reference}
            <br />
            {slip.postedAt}
          </p>
        </div>
        <StatusLabel status={slip.status} />
      </header>

      <div className="relative grid grid-cols-2">
        <CenterLine balanced={balanced} />
        <Side
          side="debit"
          label={t("debit")}
          totalLabel={t("totalDebit")}
          entries={slip.debit}
          total={slip.totalDebit}
        />
        <Side
          side="credit"
          label={t("credit")}
          totalLabel={t("totalCredit")}
          entries={slip.credit}
          total={slip.totalCredit}
          className={cn(!balanced && "translate-y-2")}
        />
      </div>

      <p
        className={cn(
          "px-4 pt-3 pb-3 text-center text-xs",
          balanced ? "text-muted-foreground" : "pt-5 font-semibold text-destructive",
        )}
      >
        {balanced ? t("balanced") : t("unbalanced")}
      </p>
    </article>
  );
}

function CenterLine({ balanced }: { balanced: boolean }) {
  if (balanced) {
    return (
      <div aria-hidden className="absolute inset-y-0 left-1/2 w-0.5 -translate-x-1/2 bg-primary">
        <span className="absolute bottom-2.5 left-1/2 grid size-5 -translate-x-1/2 place-items-center rounded-sm bg-primary text-sm leading-none font-bold text-primary-foreground">
          =
        </span>
      </div>
    );
  }
  return (
    <div aria-hidden className="absolute inset-y-0 left-1/2 w-0">
      <span className="absolute top-0 bottom-[calc(50%+0.375rem)] -left-[5px] w-[3px] bg-destructive" />
      <span className="absolute top-[calc(50%+0.375rem)] -bottom-2 left-0.5 w-[3px] bg-destructive" />
    </div>
  );
}

function Side({
  side,
  label,
  totalLabel,
  entries,
  total,
  className,
}: {
  side: "debit" | "credit";
  label: string;
  totalLabel: string;
  entries: SlipEntry[];
  total: Rupiah;
  className?: string;
}) {
  const headingId = useId();
  const isDebit = side === "debit";
  // Every amount on a side shares one width, so digits line up beside the line.
  const width = Math.max(...[total, ...entries.map((e) => e.amount)].map((a) => formatDigits(a).length));
  const amountStyle = { minWidth: `${width}ch` };
  // Wide: name and amount share a row. Narrow: the amount goes below the name.
  const row = cn(
    "flex flex-col gap-x-3 py-2 @lg:items-baseline @lg:justify-between",
    isDebit ? "items-end pr-5 pl-4 text-right @lg:flex-row @lg:text-left" : "items-start pr-4 pl-5 @lg:flex-row-reverse @lg:text-right",
  );
  return (
    <section aria-labelledby={headingId} className={cn("flex min-w-0 flex-col", className)}>
      <h4
        id={headingId}
        className={cn("px-5 pb-1 text-xs text-muted-foreground", isDebit ? "text-right" : "text-left")}
      >
        {label}
      </h4>
      <ul className="flex-1 border-t">
        {entries.map((entry) => (
          <li key={entry.id} className={row}>
            <span className="max-w-full min-w-0 wrap-break-word">
              {entry.account}
              <span className="block text-xs text-muted-foreground tabular-nums">{entry.code}</span>
            </span>
            <span className="money inline-block text-right" style={amountStyle}>
              {formatDigits(entry.amount)}
            </span>
          </li>
        ))}
      </ul>
      <p className={cn(row, "border-t font-semibold")}>
        <span className="text-xs text-muted-foreground">{totalLabel}</span>
        <span className="money inline-block text-right text-base" style={amountStyle}>
          {formatDigits(total)}
        </span>
      </p>
    </section>
  );
}
