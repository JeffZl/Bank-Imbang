"use client";

import Link from "next/link";
import { useTranslations } from "next-intl";
import { useState } from "react";
import { LedgerPage } from "@/components/bank/ledger-pages";
import { Field, Loaded, Panel, Section, selectStyle } from "@/components/bank/page";
import { useDates } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { Input } from "@/components/ui/input";
import { Table, TableBody, TableCell, TableFooter, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { reportPeriods, type FinancialReports, type GlKey, type GlType, type ReportPeriod } from "@/lib/bank";
import { formatDigits } from "@/lib/money";
import { cn } from "@/lib/utils";

/** The balance sheet and the profit and loss, for a day that is closed and can no longer change. */
export function ReportsPage() {
  const t = useTranslations("Reports");
  const [date, setDate] = useState("");
  const query = useBank<FinancialReports>("financial_reports", { p_date: date || null }, { keep: true });
  return (
    <LedgerPage>
      <Loaded query={query} page="ledger" rows={8}>
        {(reports) => (
          <div className="grid grid-cols-1 gap-8">
            <div className="grid max-w-96 gap-1">
              <Field id="date" label={t("closedDay")}>
                <Input
                  id="date"
                  type="date"
                  min={reports.firstDate}
                  max={reports.lastDate}
                  value={date || reports.date}
                  onChange={(event) => setDate(event.target.value)}
                />
              </Field>
              <p className="text-xs text-muted-foreground">{t("closedDayHint")}</p>
            </div>
            <BalanceSheet reports={reports} />
            <ProfitAndLoss reports={reports} />
          </div>
        )}
      </Loaded>
    </LedgerPage>
  );
}

/** Two sides that meet at one line, like the slip of a journal. */
function BalanceSheet({ reports: { balance, date } }: { reports: FinancialReports }) {
  const t = useTranslations("Reports");
  const dates = useDates();
  const agrees = balance.assets === balance.liabilitiesAndEquity;
  const of = (type: GlType) => balance.accounts.filter((account) => account.type === type && account.amount !== 0);
  return (
    <Section title={t("balanceSheet", { date: dates.date(date) })}>
      <Panel className="grid overflow-hidden lg:grid-cols-2">
        <div className="flex flex-col max-lg:border-b-2 max-lg:border-primary lg:border-r-2 lg:border-primary">
          <Group title={t("assets")}>
            {of("asset").map((account) => (
              <Row key={account.code} account={account} value={account.amount} />
            ))}
          </Group>
          <Total label={t("totalAssets")} value={balance.assets} />
        </div>
        <div className="flex flex-col">
          <Group title={t("liabilities")}>
            {of("liability").map((account) => (
              <Row key={account.code} account={account} value={account.amount} />
            ))}
            <Row label={t("totalLiabilities")} value={balance.liabilities} strong />
          </Group>
          <Group title={t("equity")}>
            {of("equity").map((account) => (
              <Row key={account.code} account={account} value={account.amount} />
            ))}
            {balance.profitBefore === 0 ? null : <Row label={t("profitBefore")} value={balance.profitBefore} />}
            <Row label={t("profitYear", { year: date.slice(0, 4) })} value={balance.profitYear} />
            <Row label={t("totalEquity")} value={balance.equity} strong />
          </Group>
          <Total label={t("totalLiabilitiesEquity")} value={balance.liabilitiesAndEquity} />
        </div>
      </Panel>
      <p className={agrees ? "text-success" : "font-semibold text-destructive"}>{t(agrees ? "agrees" : "differs")}</p>
    </Section>
  );
}

function Group({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <div className="px-4 pt-4 pb-2">
      <h3 className="pb-1 text-xs text-muted-foreground">{title}</h3>
      <dl>{children}</dl>
    </div>
  );
}

function Row({
  account,
  label,
  value,
  strong = false,
}: {
  account?: { code: string; key: GlKey };
  label?: string;
  value: number;
  strong?: boolean;
}) {
  return (
    <div className={cn("flex items-center justify-between gap-4 py-1.5", strong && "border-t font-semibold")}>
      <dt className="min-w-0 wrap-break-word">{account ? <AccountLink account={account} /> : label}</dt>
      <dd className="money shrink-0 text-right">{formatDigits(value)}</dd>
    </div>
  );
}

function AccountLink({ account }: { account: { code: string; key: GlKey } }) {
  const gl = useTranslations("Gl");
  return (
    <Link href={`/ledger/accounts/${account.code}`} className="underline-offset-4 hover:underline max-md:inline-flex max-md:min-h-11 max-md:items-center">
      {gl(account.key)}
    </Link>
  );
}

function Total({ label, value }: { label: string; value: number }) {
  return (
    <dl className="mt-auto flex items-center justify-between gap-4 bg-primary-subtle px-4 py-3 font-semibold text-primary">
      <dt>{label}</dt>
      <dd className="money shrink-0 text-right">{formatDigits(value)}</dd>
    </dl>
  );
}

function ProfitAndLoss({ reports: { result, date } }: { reports: FinancialReports }) {
  const t = useTranslations("Reports");
  const dates = useDates();
  // A phone has room for one column of amounts.
  const [period, setPeriod] = useState<ReportPeriod>("month");
  const column = (key: ReportPeriod) => cn("money text-right last:pr-4", key !== period && "max-md:hidden", key === period && "max-md:pr-4");
  const amounts = (values: Record<ReportPeriod, number>, className = "") =>
    reportPeriods.map((key) => (
      <TableCell key={key} className={cn(column(key), values[key] === 0 && "text-muted-foreground", className)}>
        {values[key] === 0 ? "–" : formatDigits(values[key])}
      </TableCell>
    ));
  const loss = result.profit[period] < 0;
  return (
    <Section title={t("profitLoss", { date: dates.date(date) })}>
      <div className="md:hidden">
        <Field id="period" label={t("period")}>
          <select id="period" className={selectStyle} value={period} onChange={(event) => setPeriod(event.target.value as ReportPeriod)}>
            {reportPeriods.map((key) => (
              <option key={key} value={key}>
                {t(key)}
              </option>
            ))}
          </select>
        </Field>
      </div>
      <Panel className="overflow-hidden">
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead className="pl-4">{t("account")}</TableHead>
              {reportPeriods.map((key) => (
                <TableHead key={key} className={column(key)}>
                  {t(key)}
                </TableHead>
              ))}
            </TableRow>
          </TableHeader>
          {(["income", "expense"] as const).map((type) => (
            <TableBody key={type} className="border-b">
              <TableRow className="hover:bg-transparent">
                <th colSpan={4} scope="rowgroup" className="px-4 pt-4 pb-1 text-left text-xs font-normal text-muted-foreground">
                  {t(type)}
                </th>
              </TableRow>
              {result.accounts
                .filter((account) => account.type === type)
                .map((account) => (
                  <TableRow key={account.code}>
                    <TableCell className="pl-4 whitespace-normal">
                      <AccountLink account={account} />
                    </TableCell>
                    {amounts(account)}
                  </TableRow>
                ))}
              <TableRow className="hover:bg-transparent">
                <TableCell className="pl-4 font-semibold whitespace-normal">{t(type === "income" ? "totalIncome" : "totalExpense")}</TableCell>
                {amounts(result[type], "font-semibold")}
              </TableRow>
            </TableBody>
          ))}
          <TableFooter>
            <TableRow className="bg-primary-subtle text-primary hover:bg-primary-subtle">
              <TableCell className="pl-4 font-semibold whitespace-normal">{t("profit")}</TableCell>
              {amounts(result.profit, "font-semibold text-primary")}
            </TableRow>
          </TableFooter>
        </Table>
      </Panel>
      <p className="max-w-prose text-muted-foreground">{t(loss ? "lossNote" : "profitNote")}</p>
    </Section>
  );
}
