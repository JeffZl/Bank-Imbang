"use client";

import { ArrowLeft, ChevronRight } from "lucide-react";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useFormatter, useTranslations } from "next-intl";
import { useState } from "react";
import { useMoney } from "@/components/bank/money";
import { Details, Field, Loaded, MoreButton, Page, Panel, ReasonForm, Section, Tabs } from "@/components/bank/page";
import { Money, useCodeText, useDates, usePersonText, useProductText } from "@/components/bank/text";
import { useBank, useBankPages } from "@/components/bank/use-bank";
import { StateMessage } from "@/components/states";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { loanViews, type Application, type ApplicationDetail, type Loan, type LoanBook, type LoanDetail, type LoanRow } from "@/lib/bank";
import type { Reply } from "@/lib/sandbox";
import { cn } from "@/lib/utils";

const linkStyle = "text-primary underline underline-offset-4 max-md:inline-flex max-md:min-h-11 max-md:items-center";
const rowStyle = "flex min-h-14 items-center gap-3 px-4 py-2 -outline-offset-2 transition-colors hover:bg-primary-subtle aria-[current=true]:bg-primary-subtle";

export const loanHref = (loan: Pick<Loan, "id" | "status">) => `/loans?view=${loan.status === "running" ? "running" : "ended"}&id=${loan.id}`;

export function usePercent() {
  const format = useFormatter();
  return (value: number) => `${format.number(value, { maximumFractionDigits: 2 })}%`;
}

export function LoansPage() {
  const t = useTranslations("Loans");
  const nav = useTranslations("Navigation");
  const params = useSearchParams();
  const view = loanViews.find((name) => name === params.get("view")) ?? "applications";
  const id = Number(params.get("id")) || undefined;
  const href = view === "applications" ? "/loans" : `/loans?view=${view}`;
  const query = useBankPages<never, number, LoanBook>("loan_book", { p_view: view }, (next) => ({ p_before: next }));
  const pages = (query.data?.pages ?? []) as Partial<LoanBook>[];
  const applications = pages.flatMap((page) => page.applications ?? []);
  const loans = pages.flatMap((page) => page.loans ?? []);
  const aboutLoans = view === "running" || view === "overdue" || view === "ended";
  const empty = applications.length + loans.length === 0;

  return (
    <Page title={nav("loans")} intro={t("intro")}>
      <div className="grid grid-cols-1 items-start gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,28rem)]">
        <div className={cn("grid grid-cols-1 gap-4", id && "max-lg:hidden")}>
          <Tabs
            label={nav("loans")}
            current={href}
            tabs={loanViews.map((name) => ({ href: name === "applications" ? "/loans" : `/loans?view=${name}`, name: t(`tab_${name}`) }))}
          />
          <Loaded page="loans" query={{ ...query, data: query.data?.pages[0] as Reply<LoanBook> | undefined }}>
            {(first) => (
              <>
                {view === "overdue" ? <Levels levels={first.levels} /> : null}
                {empty ? (
                  <StateMessage kind="empty" title={t(`empty_${view}`)} body={t(aboutLoans ? "emptyLoans" : "emptyApplications")} />
                ) : (
                  <Panel className="overflow-hidden">
                    {aboutLoans ? (
                      <LoanList loans={loans} view={view} selected={id} />
                    ) : (
                      <ApplicationList applications={applications} view={view} selected={id} />
                    )}
                    <MoreButton query={query} />
                  </Panel>
                )}
              </>
            )}
          </Loaded>
        </div>
        {id ? (
          <div className="grid grid-cols-1 gap-3 lg:sticky lg:top-18">
            <Button variant="ghost" className="-ml-3 justify-self-start lg:hidden" asChild>
              <Link href={href}>
                <ArrowLeft aria-hidden />
                {t("backToList")}
              </Link>
            </Button>
            {aboutLoans ? <LoanPanel key={`loan-${id}`} id={id} /> : <ApplicationPanel key={`application-${id}`} id={id} />}
          </div>
        ) : empty ? null : (
          <p className="text-muted-foreground max-lg:hidden">{t("chooseOne")}</p>
        )}
      </div>
    </Page>
  );
}

/** How much is lent, by how late it is. */
function Levels({ levels }: { levels: LoanBook["levels"] }) {
  const t = useTranslations("Loans");
  return (
    <Panel>
      <table className="w-full">
        <thead>
          <tr className="border-b text-left text-xs text-muted-foreground">
            <th scope="col" className="px-4 py-2 font-normal">{t("daysLate")}</th>
            <th scope="col" className="px-2 py-2 text-right font-normal">{t("count")}</th>
            <th scope="col" className="px-4 py-2 text-right font-normal">{t("principalLeft")}</th>
          </tr>
        </thead>
        <tbody>
          {levels.map(({ level, loans, principal }) => (
            <tr key={level} className="border-b last:border-b-0">
              <th scope="row" className="px-4 py-2 text-left font-normal">{t(`level_${level}`)}</th>
              <td className="px-2 py-2 text-right tabular-nums">{loans}</td>
              <td className="px-4 py-2 text-right"><Money value={principal} /></td>
            </tr>
          ))}
        </tbody>
      </table>
    </Panel>
  );
}

export function ApplicationList({ applications, view = "applications", selected }: { applications: Application[]; view?: string; selected?: number }) {
  const t = useTranslations("Loans");
  const dates = useDates();
  return (
    <ul>
      {applications.map((item) => (
        <li key={item.id} className="border-b last:border-b-0">
          <Link
            href={`/loans?${view === "applications" ? "" : `view=${view}&`}id=${item.id}`}
            scroll={false}
            aria-current={item.id === selected ? "true" : undefined}
            className={rowStyle}
          >
            <span className="grid min-w-0 grow">
              <span className="truncate font-semibold">{item.account.name}</span>
              <span className="text-xs text-muted-foreground">
                {t(`purpose_${item.purpose}`)}, {t("months", { months: item.months })}
                <br />
                {dates.dateTime(item.appliedAt)}
              </span>
            </span>
            <span className="grid shrink-0 justify-items-end gap-1">
              <Money value={item.amount} className="font-semibold" />
              <StatusLabel status={item.status} />
            </span>
            <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
          </Link>
        </li>
      ))}
    </ul>
  );
}

function LoanList({ loans, view, selected }: { loans: LoanRow[]; view: string; selected?: number }) {
  const t = useTranslations("Loans");
  const dates = useDates();
  return (
    <ul>
      {loans.map((loan) => (
        <li key={loan.id} className="border-b last:border-b-0">
          <Link href={`/loans?view=${view}&id=${loan.id}`} scroll={false} aria-current={loan.id === selected ? "true" : undefined} className={rowStyle}>
            <span className="grid min-w-0 grow">
              <span className="truncate font-semibold">{loan.customer.name}</span>
              <span className="text-xs text-muted-foreground">
                {t("paidOf", { paid: loan.paid, months: loan.months })}
                {loan.next && loan.daysLate === 0 ? (
                  <>
                    <br />
                    {t("nextOn", { date: dates.date(loan.next.dueOn) })}
                  </>
                ) : null}
              </span>
            </span>
            <span className="grid shrink-0 justify-items-end gap-1 text-right">
              <Money value={loan.status === "running" ? loan.principalLeft : loan.amount} className="font-semibold" />
              {loan.daysLate > 0 ? (
                <span className="text-xs text-destructive">{t("late", { days: loan.daysLate })}</span>
              ) : loan.status === "running" ? null : (
                <StatusLabel status={loan.status} />
              )}
            </span>
            <ChevronRight aria-hidden className="size-4 shrink-0 text-muted-foreground" />
          </Link>
        </li>
      ))}
    </ul>
  );
}

function CustomerLink({ id, name }: { id: number; name: string }) {
  return (
    <h2 className="text-base font-semibold">
      <Link href={`/customers/${id}`} className="underline-offset-4 hover:underline max-md:inline-flex max-md:min-h-11 max-md:items-center">
        {name}
      </Link>
    </h2>
  );
}

/** The numbers behind the rules, unless one of them already refused. */
const allowed = ({ quote }: Application) => (quote && "fits" in quote ? quote : null);

/** Income, debts, and the ratio that decides. Also shown to the supervisor. */
export function useApplicationRows() {
  const t = useTranslations("Loans");
  const dates = useDates();
  const percent = usePercent();
  return (item: Application): [string, React.ReactNode][] => {
    const { plan } = item;
    const quote = allowed(item);
    return [
      [t("purpose"), t(`purpose_${item.purpose}`)],
      [t("term"), t("termRate", { months: item.months, rate: percent(plan.rate) })],
      [t("installment"), <Money key="installment" value={plan.installment} />],
      [t("interestTotal"), <Money key="interest" value={plan.interest} />],
      [t("income"), <Money key="income" value={item.income} />],
      ...(quote
      ? ([
          [t("otherDebts"), <Money key="debts" value={quote.otherDebts} />],
          [t("loanDebts"), <Money key="loans" value={quote.loanDebts} />],
          [
            t("ratio"),
            <span key="ratio" className={cn("tabular-nums", !quote.fits && "font-semibold text-destructive")}>
              {t("ratioValue", { ratio: percent(quote.ratio), max: percent(quote.maxRatio) })}
            </span>,
          ],
        ] as [string, React.ReactNode][])
      : []),
      [t("appliedOn"), dates.date(item.appliedOn)],
    ];
  };
}

function ApplicationPanel({ id }: { id: number }) {
  const t = useTranslations("Loans");
  const dates = useDates();
  const person = usePersonText();
  const product = useProductText();
  const codeText = useCodeText();
  const rows = useApplicationRows();
  const query = useBank<ApplicationDetail>("loan_application", { p_id: id });
  return (
    <Loaded page="loans" query={query}>
      {(item) => (
        <Panel>
          <div className="grid gap-1 border-b p-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <CustomerLink id={item.account.customerId} name={item.account.name} />
              <StatusLabel status={item.status} />
            </div>
            <Money value={item.amount} className="text-xl font-bold" />
            {item.returned ? <p className="text-waiting">{t("returned", { reason: codeText(item.returned) })}</p> : null}
            {item.quote && !allowed(item) ? <p className="text-destructive">{codeText(item.quote.code)}</p> : null}
            {allowed(item)?.fits === false ? <p className="text-destructive">{codeText("ratio_too_high")}</p> : null}
          </div>
          <div className="border-b p-4">
            <Details
              rows={[
                ...rows(item),
                [t("reviewedBy"), item.reviewedBy ? person(item.reviewedBy) : null],
                [t("reviewedAt"), item.reviewedAt ? dates.dateTime(item.reviewedAt) : null],
                [t("note"), item.note],
              ]}
            />
          </div>
          <div className="grid gap-2 border-b p-4">
            <h3 className="font-semibold">{t("accounts")}</h3>
            <ul className="grid gap-1">
              {item.accounts.map((account) => (
                <li key={account.id} className="flex flex-wrap items-center justify-between gap-2">
                  <span className="text-muted-foreground tabular-nums">
                    {product(account.product)} {account.number}
                  </span>
                  {account.status === "active" ? <Money value={account.available} /> : <StatusLabel status={account.status} />}
                </li>
              ))}
            </ul>
            <h3 className="mt-2 font-semibold">{t("otherLoans")}</h3>
            {item.loans.length === 0 ? (
              <p className="text-muted-foreground">{t("noOtherLoans")}</p>
            ) : (
              <ul className="grid gap-1">
                {item.loans.map((loan) => (
                  <li key={loan.id} className="flex flex-wrap items-center justify-between gap-2">
                    <Link href={loanHref(loan)} className={linkStyle}>
                      {t("paidOf", { paid: loan.paid, months: loan.months })}
                    </Link>
                    <Money value={loan.principalLeft} />
                  </li>
                ))}
              </ul>
            )}
          </div>
          {item.canReview ? (
            <Review item={item} />
          ) : (
            <div className="p-4">
              {item.requestId ? (
                <Button asChild>
                  <Link href={`/approvals?id=${item.requestId}`}>{t("openRequest")}</Link>
                </Button>
              ) : item.loanId ? (
                <Button asChild>
                  <Link href={`/loans?view=running&id=${item.loanId}`}>{t("openLoan")}</Link>
                </Button>
              ) : (
                <p className="text-muted-foreground">{t(item.status === "review" ? "waitingForOfficer" : "nothingToDo")}</p>
              )}
            </div>
          )}
        </Panel>
      )}
    </Loaded>
  );
}

function Review({ item }: { item: ApplicationDetail }) {
  const t = useTranslations("Loans");
  const codeText = useCodeText();
  const { busy, decide } = useMoney();
  const [rejecting, setRejecting] = useState(false);
  const [note, setNote] = useState("");
  const [message, setMessage] = useState<string | null>(null);
  const possible = allowed(item)?.fits === true;

  async function send(forward: boolean, text: string) {
    setMessage(null);
    const reply = await decide("review_application", { p_id: item.id, p_send: forward, p_note: text });
    // The page loads the application again and shows its new status.
    if (reply.code !== "ok" && reply.code !== "held") setMessage(codeText(reply.code));
  }
  return (
    <div className="grid gap-3 p-4">
      {rejecting ? (
        <ReasonForm
          id="reject-reason"
          label={t("rejectReason")}
          hint={t("rejectHint")}
          submit={t("rejectNow")}
          cancel={t("back")}
          destructive
          onSubmit={(reason) => send(false, reason)}
          onCancel={() => setRejecting(false)}
        />
      ) : (
        <>
          {possible ? (
            <Field id="review-note" label={t("reviewNote")} hint={t("reviewHint")}>
              <Input id="review-note" aria-describedby="review-note-hint" maxLength={200} value={note} onChange={(event) => setNote(event.target.value)} />
            </Field>
          ) : null}
          <div className="flex flex-wrap gap-2">
            <Button disabled={busy || !possible} onClick={() => void send(true, note)}>
              {t("sendToSupervisor")}
            </Button>
            <Button variant="outline" disabled={busy} onClick={() => setRejecting(true)}>
              {t("reject")}
            </Button>
          </div>
        </>
      )}
      <p role="status" className="text-destructive empty:hidden">
        {message}
      </p>
    </div>
  );
}

function LoanPanel({ id }: { id: number }) {
  const t = useTranslations("Loans");
  const dates = useDates();
  const percent = usePercent();
  const query = useBank<LoanDetail>("loan", { p_id: id });
  return (
    <Loaded page="loans" query={query}>
      {(loan) => (
        <div className="grid grid-cols-1 gap-6">
          <Panel>
            <div className="grid gap-1 border-b p-4">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <CustomerLink id={loan.customer.id} name={loan.customer.name} />
                <StatusLabel status={loan.status} />
              </div>
              <Money value={loan.principalLeft} className="text-xl font-bold" />
              <p className="text-muted-foreground">{t("principalLeft")}</p>
              {loan.daysLate > 0 ? <p className="font-semibold text-destructive">{t("late", { days: loan.daysLate })}</p> : null}
              {loan.daysLate > loan.stopDays ? <p className="text-muted-foreground">{t("stopped", { days: loan.stopDays })}</p> : null}
            </div>
            <div className="border-b p-4">
              <Details
                rows={[
                  [t("amount"), <Money key="amount" value={loan.amount} />],
                  [t("term"), t("termRate", { months: loan.months, rate: percent(loan.rate) })],
                  [t("installment"), <Money key="installment" value={loan.installment} />],
                  [t("paid"), t("paidOf", { paid: loan.paid, months: loan.months })],
                  [t("payoff"), loan.payoff ? <Money key="payoff" value={loan.payoff.total} /> : null],
                  [t("inBooks"), loan.status === "running" ? <Money key="books" value={loan.inBooks} /> : null],
                  [t("writtenOff"), loan.writtenOff === null ? null : <Money key="written" value={loan.writtenOff} />],
                  [t("account"), <span key="account" className="tabular-nums">{loan.account}</span>],
                  [t("startedOn"), dates.date(loan.startedOn)],
                  [t("endedOn"), loan.endedOn ? dates.date(loan.endedOn) : null],
                ]}
              />
            </div>
            <div className="flex flex-wrap gap-x-4 gap-y-1 p-4">
              <Link href={`/loans?view=decided&id=${loan.applicationId}`} className={linkStyle}>
                {t("openApplication")}
              </Link>
              <Link href={`/journals/${loan.payoutJournal}`} className={linkStyle}>
                {t("openPayout")}
              </Link>
              {loan.request ? (
                <Link href={`/approvals?id=${loan.request.id}`} className={linkStyle}>
                  {t("openRequest")}
                </Link>
              ) : null}
            </div>
            {loan.canWriteOff ? <WriteOff id={loan.id} /> : null}
          </Panel>
          {loan.payments.length > 0 ? (
            <Section title={t("payments")}>
              <Panel className="overflow-hidden">
                <ul>
                  {loan.payments.map((payment) => (
                    <li key={payment.id} className="border-b last:border-b-0">
                      <Link href={`/journals/${payment.journalId}`} className={cn(rowStyle, "justify-between")}>
                        <span className="grid min-w-0">
                          <span>{payment.kind === "payoff" ? t("paidOff") : t("number", { number: payment.number })}</span>
                          <span className="text-xs text-muted-foreground tabular-nums">
                            {payment.reference}
                            <br />
                            {dates.date(payment.paidOn)}
                          </span>
                        </span>
                        <Money value={payment.total} />
                      </Link>
                    </li>
                  ))}
                </ul>
              </Panel>
            </Section>
          ) : null}
          <Section title={t("schedule")}>
            <Panel>
              <ol>
                {loan.schedule.map((row) => (
                  <li key={row.number} className="flex items-start justify-between gap-3 border-b px-4 py-2 last:border-b-0">
                    <span className="grid min-w-0">
                      <span>
                        {t("number", { number: row.number })}, {dates.date(row.dueOn)}
                      </span>
                      <span className="text-xs text-muted-foreground">
                        {t("principal")} <Money value={row.principal} />
                        <br />
                        {t("interest")} <Money value={row.interest} />
                        {row.lateFee > 0 ? (
                          <>
                            <br />
                            {t("lateFee")} <Money value={row.lateFee} />
                          </>
                        ) : null}
                      </span>
                    </span>
                    <span className="grid shrink-0 justify-items-end">
                      <Money value={row.total} />
                      {row.status === "open" ? null : (
                        <span className={cn("text-xs", row.status === "paid" ? "text-success" : row.status === "late" ? "text-destructive" : "text-primary")}>
                          {t(row.settled ? "row_settled" : `row_${row.status}`)}
                        </span>
                      )}
                    </span>
                  </li>
                ))}
              </ol>
            </Panel>
          </Section>
        </div>
      )}
    </Loaded>
  );
}

function WriteOff({ id }: { id: number }) {
  const t = useTranslations("Loans");
  const codeText = useCodeText();
  const { decide } = useMoney();
  const [asking, setAsking] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  async function submit(reason: string) {
    const reply = await decide("request_write_off", { p_loan: id, p_reason: reason });
    setAsking(false);
    setMessage(reply.code === "ok" || reply.code === "held" ? null : codeText(reply.code));
  }
  return (
    <div className="grid gap-2 border-t p-4">
      {asking ? (
        <ReasonForm
          id="write-off-reason"
          label={t("writeOffReason")}
          hint={t("writeOffHint")}
          submit={t("writeOffNow")}
          cancel={t("back")}
          destructive
          onSubmit={submit}
          onCancel={() => setAsking(false)}
        />
      ) : (
        <Button variant="outline" className="justify-self-start" onClick={() => { setMessage(null); setAsking(true); }}>
          {t("writeOff")}
        </Button>
      )}
      <p role="status" className="text-destructive empty:hidden">
        {message}
      </p>
    </div>
  );
}
