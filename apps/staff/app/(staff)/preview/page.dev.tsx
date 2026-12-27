import { useTranslations } from "next-intl";
import { Sidebar } from "@/components/navigation";
import { Slip, type SlipData } from "@/components/slip";
import { LoadingRows, StateMessage } from "@/components/states";
import { StatusLabel, statuses } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { formatDigits, formatRupiah } from "@/lib/money";

export default function PreviewPage() {
  const t = useTranslations("Preview");
  const states = useTranslations("States");

  const transfer: SlipData = {
    title: t("transfer"),
    reference: "TRF-20260115-000482",
    postedAt: "15/01/2026 10:42 WIB",
    status: "completed",
    debit: [{ id: "d1", account: t("accountOf", { name: "Budi" }), code: "2010", amount: 50_000_000n }],
    credit: [{ id: "c1", account: t("accountOf", { name: "Sari" }), code: "2010", amount: 50_000_000n }],
    totalDebit: 50_000_000n,
    totalCredit: 50_000_000n,
  };
  const withFee: SlipData = {
    title: t("transferWithFee"),
    reference: "TRF-20260115-000517",
    postedAt: "15/01/2026 11:08 WIB",
    status: "processing",
    debit: [
      {
        id: "d1",
        account: t("accountOf", { name: "Raden Ayu Kusumaningtyas Wulandari" }),
        code: "2010",
        amount: 1_002_500n,
      },
    ],
    credit: [
      { id: "c1", account: t("clearing"), code: "2310", amount: 1_000_000n },
      { id: "c2", account: t("feeIncome"), code: "4010", amount: 2_500n },
    ],
    totalDebit: 1_002_500n,
    totalCredit: 1_002_500n,
  };
  const broken: SlipData = {
    ...withFee,
    title: t("brokenExample"),
    status: "rejected",
    credit: withFee.credit.slice(0, 1),
    totalCredit: 1_000_000n,
  };
  const rows = [
    { slip: transfer, amount: 50_000_000n },
    { slip: withFee, amount: 1_002_500n },
    { slip: { ...transfer, reference: "TRF-20260115-000533", status: "held" as const }, amount: 125_000_000n },
    { slip: { ...withFee, reference: "TRF-20260114-000391", status: "returned" as const }, amount: 750_000n },
  ];

  return (
    <div className="grid gap-10">
      <div className="grid gap-1">
        <h1 className="text-xl font-semibold">{t("title")}</h1>
        <p className="text-muted-foreground">{t("intro")}</p>
      </div>

      <Section title={t("slip")}>
        <div className="grid items-start gap-4 xl:grid-cols-2">
          <Slip slip={withFee} />
          <Slip slip={broken} />
        </div>
      </Section>

      <Section title={t("listAndDetail")}>
        <div className="grid grid-cols-1 items-start gap-4 xl:grid-cols-[minmax(0,1fr)_28rem]">
          <div className="rounded-md border bg-surface">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>{t("reference")}</TableHead>
                  <TableHead className="max-md:hidden">{t("kind")}</TableHead>
                  <TableHead className="text-right">{t("amount")}</TableHead>
                  <TableHead className="max-md:hidden">{t("status")}</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {rows.map(({ slip, amount }, i) => (
                  <TableRow key={slip.reference} data-state={i === 0 ? "selected" : undefined}>
                    <TableCell className="tabular-nums">
                      {slip.reference}
                      <span className="mt-1 block md:hidden">
                        <StatusLabel status={slip.status} />
                      </span>
                    </TableCell>
                    <TableCell className="max-md:hidden">{slip.title}</TableCell>
                    <TableCell className="money text-right">{formatDigits(amount)}</TableCell>
                    <TableCell className="max-md:hidden">
                      <StatusLabel status={slip.status} />
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </div>
          <Slip slip={transfer} />
        </div>
      </Section>

      <Section title={t("buttons")}>
        <div className="flex flex-wrap gap-3">
          <Button>{t("approve", { amount: formatRupiah(50_000_000n) })}</Button>
          <Button variant="outline">{t("reject")}</Button>
          <Button variant="ghost">{t("seeSlip")}</Button>
          <Button variant="destructive">{t("freeze")}</Button>
          <Button disabled>{t("sending", { amount: formatRupiah(50_000_000n) })}</Button>
        </div>
      </Section>

      <Section title={t("form")}>
        <div className="grid max-w-2xl gap-4 md:grid-cols-2">
          <div className="grid content-start gap-1">
            <label htmlFor="preview-reason">{t("reason")}</label>
            <Input id="preview-reason" aria-describedby="preview-reason-hint" />
            <p id="preview-reason-hint" className="text-xs text-muted-foreground">
              {t("reasonHint")}
            </p>
          </div>
          <div className="grid content-start gap-1">
            <label htmlFor="preview-account">{t("account")}</label>
            <Input
              id="preview-account"
              inputMode="numeric"
              defaultValue="1020 3040 57"
              aria-invalid
              aria-describedby="preview-account-error"
            />
            <p id="preview-account-error" className="text-xs text-destructive">
              {t("accountError")}
            </p>
          </div>
        </div>
      </Section>

      <Section title={t("statuses")}>
        <div className="flex flex-wrap gap-2">
          {statuses.map((status) => (
            <StatusLabel key={status} status={status} />
          ))}
        </div>
      </Section>

      <Section title={t("states")}>
        <div className="grid items-start gap-4 xl:grid-cols-2">
          <LoadingRows rows={2} />
          <StateMessage kind="empty" title={t("emptyTitle")} body={t("emptyBody")} />
          <StateMessage
            kind="error"
            title={states("errorTitle")}
            body={states("errorBody")}
            action={<Button variant="outline">{states("retry")}</Button>}
          />
          <StateMessage
            kind="offline"
            title={states("offlineTitle")}
            body={states("offlineBody")}
          />
        </div>
      </Section>

      <Section title={t("type")}>
        <div className="grid gap-2">
          <p className="text-xl font-semibold">{t("typeHeading")}</p>
          <p className="text-base font-semibold">{t("typeTitle")}</p>
          <p>{t("typeBody")}</p>
          <p className="text-xs text-muted-foreground">{t("typeSmall")}</p>
          <div className="w-fit text-right">
            <p className="money">{formatRupiah(111_111_111n)}</p>
            <p className="money">{formatRupiah(888_888_888n)}</p>
          </div>
        </div>
      </Section>

      <Section title={t("menu")}>
        <div className="w-24 rounded-md border bg-surface max-md:hidden lg:w-56"
        >
          <Sidebar showAll />
        </div>
      </Section>
    </div>
  );
}

function Section({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <section className="grid min-w-0 gap-3">
      <h2 className="text-base font-semibold">{title}</h2>
      {children}
    </section>
  );
}
