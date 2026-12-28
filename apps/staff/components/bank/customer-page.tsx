"use client";

import Link from "next/link";
import { useFormatter, useTranslations } from "next-intl";
import { useRef, useState } from "react";
import { CounterLink } from "@/components/bank/cash-page";
import { ProductField } from "@/components/bank/customers-page";
import { Details, Loaded, MoreButton, Page, Panel, ReasonForm, Section } from "@/components/bank/page";
import { loanHref } from "@/components/bank/loans-page";
import { useMoney } from "@/components/bank/money";
import { RequestList } from "@/components/bank/requests";
import { Money, useCodeText, useDates, usePersonText, useProductText } from "@/components/bank/text";
import { useBank, useBankPages } from "@/components/bank/use-bank";
import { useSandbox } from "@/components/sandbox-provider";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import type { Activity, Card, Customer, Product } from "@/lib/bank";
import { callApi } from "@/lib/supabase-browser";

/** Everything about one customer. Opening this page is recorded. */
export function CustomerPage({ id }: { id: number }) {
  const t = useTranslations("Customers");
  const query = useBank<Customer>("customer", { p_id: id });
  const customer = query.data && "name" in query.data ? query.data : null;
  return (
    <Page title={customer?.name ?? t("title")} intro={customer ? t("recorded") : undefined}>
      <Loaded query={query} page="customers">
        {(data) => (
          <div className="grid grid-cols-1 items-start gap-8 xl:grid-cols-[minmax(0,1fr)_minmax(0,24rem)]">
            <div className="grid grid-cols-1 gap-8">
              {data.openCase ? (
                <div className="flex flex-wrap items-center justify-between gap-3 rounded-md bg-waiting-subtle p-4 text-waiting">
                  <p className="font-semibold">{t("caseOpen")}</p>
                  <Button variant="outline" asChild>
                    <Link href={`/fraud?id=${data.openCase}`}>{t("seeCase")}</Link>
                  </Button>
                </div>
              ) : null}
              {data.requests.length > 0 ? (
                <Section title={t("waiting")}>
                  <Panel className="overflow-hidden">
                    <RequestList requests={data.requests} />
                  </Panel>
                </Section>
              ) : null}
              <Accounts customer={data} onOpened={() => void query.refetch()} />
              <Loans customer={data} />
              <ActivityList id={id} />
            </div>
            <div className="grid grid-cols-1 gap-8">
              <Personal customer={data} />
              {data.card ? <CardPanel customer={data} card={data.card} /> : null}
              <History customer={data} />
            </div>
          </div>
        )}
      </Loaded>
    </Page>
  );
}

function Personal({ customer }: { customer: Customer }) {
  const t = useTranslations("Customers");
  const dates = useDates();
  return (
    <Section title={t("details")}>
      <Panel className="grid gap-3 p-4">
        <Details
          rows={[
            [t("cif"), <span key="cif" className="tabular-nums">{customer.cif}</span>],
            [t("birthDate"), dates.date(customer.birthDate)],
            [t("nationalId"), <span key="id" className="tabular-nums">{customer.nationalId}</span>],
            [t("dailyLeft"), <Money key="left" value={customer.dailyLeft} />],
            [t("ownLimit"), customer.ownLimit === null ? t("noOwnLimit") : <Money key="own" value={customer.ownLimit} />],
          ]}
        />
        {customer.playable ? (
          <p className="text-xs text-muted-foreground">{t(customer.demoPin === false ? "ownPin" : "playable")}</p>
        ) : null}
        {customer.role === "customer_service" && customer.playable ? <ResetPin customer={customer.id} /> : null}
      </Panel>
    </Section>
  );
}

/** Loans and an open application. Only those who work with loans can open them. */
function Loans({ customer }: { customer: Customer }) {
  const t = useTranslations("Loans");
  const { loans, application, canSeeLoans } = customer;
  if (loans.length === 0 && !application) return null;
  const style = "flex min-h-14 items-center justify-between gap-3 px-4 py-2";
  const rows = [
    ...(application
      ? [{ key: "application", href: `/loans?id=${application.id}`, title: t("application"), detail: t("months", { months: application.months }), amount: application.amount, status: "review" as const, late: 0 }]
      : []),
    ...loans.map((loan) => ({
      key: `loan-${loan.id}`, href: loanHref(loan), title: t("loan"), detail: t("paidOf", { paid: loan.paid, months: loan.months }),
      amount: loan.status === "running" ? loan.principalLeft : loan.amount, status: loan.status, late: loan.daysLate,
    })),
  ];
  return (
    <Section title={t("title")}>
      <Panel className="overflow-hidden">
        <ul>
          {rows.map((row) => {
            const content = (
              <>
                <span className="grid min-w-0">
                  <span className="font-semibold">{row.title}</span>
                  <span className="text-xs text-muted-foreground">{row.detail}</span>
                </span>
                <span className="grid shrink-0 justify-items-end gap-1">
                  <Money value={row.amount} />
                  {row.late > 0 ? <span className="text-xs text-destructive">{t("late", { days: row.late })}</span> : <StatusLabel status={row.status} />}
                </span>
              </>
            );
            return (
              <li key={row.key} className="border-b last:border-b-0">
                {canSeeLoans ? (
                  <Link href={row.href} className={`${style} -outline-offset-2 transition-colors hover:bg-primary-subtle`}>
                    {content}
                  </Link>
                ) : (
                  <div className={style}>{content}</div>
                )}
              </li>
            );
          })}
        </ul>
      </Panel>
    </Section>
  );
}

/** Whoever blocked the card opens it again. The customer cannot undo the bank's block. */
function CardPanel({ customer, card }: { customer: Customer; card: Card }) {
  const t = useTranslations("Customers");
  const dates = useDates();
  const codeText = useCodeText();
  const { decide } = useMoney();
  const [asking, setAsking] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const blocked = card.status === "blocked";
  const canAct = customer.role === "customer_service" && !(blocked && card.blockedBy === "customer");
  async function submit(reason: string) {
    const reply = await decide("block_customer_card", { p_customer: customer.id, p_blocked: !blocked, p_reason: reason });
    setAsking(false);
    setMessage(reply.code === "ok" ? null : codeText(reply.code));
  }
  return (
    <Section title={t("card")}>
      <Panel className="grid gap-3 p-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <p className="font-semibold tabular-nums">{t("cardEnds", { number: card.number })}</p>
          <StatusLabel status={card.status} />
        </div>
        <Details
          rows={[
            [t("cardExpires"), dates.date(card.expiresOn)],
            [t("cardAccount"), <span key="account" className="tabular-nums">{card.account}</span>],
            [t("cardEach"), <Money key="each" value={card.limitEach} />],
            [t("cardDaily"), <Money key="daily" value={card.limitDaily} />],
            [t("cardUsed"), <Money key="used" value={card.usedToday} />],
          ]}
        />
        {blocked ? <p className="text-muted-foreground">{t(card.blockedBy === "staff" ? "cardByStaff" : "cardByCustomer")}</p> : null}
        {!canAct ? null : asking ? (
          <ReasonForm
            id="card-reason"
            label={t(blocked ? "unblockReason" : "blockReason")}
            hint={t(blocked ? "unblockHint" : "blockHint")}
            submit={t(blocked ? "unblockCard" : "blockCard")}
            cancel={t("cancel")}
            destructive={!blocked}
            onSubmit={submit}
            onCancel={() => setAsking(false)}
          />
        ) : (
          <Button variant="outline" className="justify-self-start" onClick={() => { setMessage(null); setAsking(true); }}>
            {t(blocked ? "unblockCard" : "blockCard")}
          </Button>
        )}
        <p role="status" className="empty:hidden">
          {message}
        </p>
      </Panel>
    </Section>
  );
}

function Accounts({ customer, onOpened }: { customer: Customer; onOpened: () => void }) {
  const t = useTranslations("Customers");
  const product = useProductText();
  const dates = useDates();
  const format = useFormatter();
  const [opening, setOpening] = useState(false);
  return (
    <Section
      title={t("accounts")}
      action={
        customer.role === "customer_service" && !opening ? (
          <Button variant="outline" onClick={() => setOpening(true)}>
            {t("openAccount")}
          </Button>
        ) : null
      }
    >
      {opening ? (
        <OpenAccount
          customer={customer.id}
          onClose={(opened) => {
            setOpening(false);
            if (opened) onOpened();
          }}
        />
      ) : null}
      <Panel className="overflow-hidden">
        <ul>
          {customer.accounts.map((account) => (
            <li key={account.id} className="flex flex-wrap items-center justify-between gap-x-6 gap-y-2 border-b p-4 last:border-b-0">
              <div className="grid gap-1">
                <p className="font-semibold wrap-break-word">{account.goal ?? product(account.product)}</p>
                {account.goal ? <p className="text-xs text-muted-foreground">{product("goal")}</p> : null}
                <p className="text-xs text-muted-foreground tabular-nums">{account.number}</p>
                {account.deposit ? (
                  <p className="text-xs text-muted-foreground tabular-nums">
                    {t("depositTerm", { months: account.deposit.months, rate: format.number(account.deposit.rate, { maximumFractionDigits: 2 }) })}
                    <br />
                    {t("depositMatures", { date: dates.date(account.deposit.maturesOn) })}
                    <br />
                    {t(`deposit_${account.deposit.atMaturity}`)}
                  </p>
                ) : null}
                {account.status === "active" ? null : <StatusLabel status={account.status} />}
              </div>
              <div className="grid grow justify-items-end">
                <Money value={account.deposit ? account.ledger : account.available} className="text-base font-semibold" />
                <p className="text-right text-xs text-muted-foreground">
                  {account.deposit ? (
                    t("depositAmount")
                  ) : (
                    <>
                      {t("available")}
                      <br />
                      {t("ledger")} <Money value={account.ledger} />
                    </>
                  )}
                  {account.held > 0 ? (
                    <>
                      <br />
                      {t("held")} <Money value={account.held} />
                    </>
                  ) : null}
                </p>
              </div>
              {customer.role === "teller" && !account.deposit ? <CounterLink number={account.number}>{t("toCounter")}</CounterLink> : null}
              <AccountAction role={customer.role} account={account} />
            </li>
          ))}
        </ul>
      </Panel>
    </Section>
  );
}

function OpenAccount({ customer, onClose }: { customer: number; onClose: (opened: boolean) => void }) {
  const t = useTranslations("Customers");
  const product = useProductText();
  const codeText = useCodeText();
  const [choice, setChoice] = useState<Product>("savings");
  const [sending, setSending] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  // Kept for the whole form, so trying again after an error never opens two.
  const key = useRef<string | null>(null);

  async function open() {
    setSending(true);
    key.current ??= crypto.randomUUID();
    const reply = await callApi("open_account", { p_key: key.current, p_customer: customer, p_product: choice });
    if (reply.code === "ok") return onClose(true);
    // An answer, even a refusal, ends that key.
    if (reply.code !== "failed") key.current = null;
    setMessage(codeText(reply.code));
    setSending(false);
  }
  return (
    <Panel className="grid gap-3 p-4">
      <ProductField value={choice} onChange={(next) => { setChoice(next); key.current = null; }} label={t("product")} name={product} />
      <p role="alert" className="text-destructive empty:hidden">
        {message}
      </p>
      <div className="flex flex-wrap gap-2">
        <Button disabled={sending} onClick={() => void open()}>
          {sending ? t("opening") : t("openProduct", { product: product(choice) })}
        </Button>
        <Button variant="outline" disabled={sending} onClick={() => onClose(false)}>
          {t("cancel")}
        </Button>
      </div>
    </Panel>
  );
}

/** The PIN goes back to the one that the demo shows. */
function ResetPin({ customer }: { customer: number }) {
  const t = useTranslations("Customers");
  const codeText = useCodeText();
  const { busy, decide } = useMoney();
  const [asking, setAsking] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  async function reset() {
    const reply = await decide("reset_pin", { p_customer: customer });
    setAsking(false);
    setMessage(reply.code === "ok" ? t("pinReset") : codeText(reply.code));
  }
  return (
    <div className="grid gap-2">
      {asking ? (
        <>
          <p>{t("resetPinBody")}</p>
          <div className="flex flex-wrap gap-2">
            <Button disabled={busy} onClick={() => void reset()}>
              {t("resetPinNow")}
            </Button>
            <Button variant="outline" disabled={busy} onClick={() => setAsking(false)}>
              {t("cancel")}
            </Button>
          </div>
        </>
      ) : (
        <Button variant="outline" className="justify-self-start" onClick={() => setAsking(true)}>
          {t("resetPin")}
        </Button>
      )}
      <p role="status" className="empty:hidden">
        {message}
      </p>
    </div>
  );
}

/** The customer came by, so nothing has to be approved. */
function WakeAccount({ account }: { account: number }) {
  const t = useTranslations("Customers");
  const codeText = useCodeText();
  const { busy, decide } = useMoney();
  const [message, setMessage] = useState<string | null>(null);
  async function wake() {
    const reply = await decide("wake_account", { p_account: account });
    setMessage(reply.code === "ok" ? t("woken") : codeText(reply.code));
  }
  return (
    <div className="grid basis-full gap-2">
      <Button variant="outline" className="justify-self-start" disabled={busy} onClick={() => void wake()}>
        {t("wake")}
      </Button>
      <p role="status" className="empty:hidden">
        {message}
      </p>
    </div>
  );
}

/** What this role can do to one account: freeze it, or ask a supervisor to open or close it. */
function AccountAction({ role, account }: { role: Customer["role"]; account: Customer["accounts"][number] }) {
  const t = useTranslations("Customers");
  const codeText = useCodeText();
  const { send, decide } = useMoney();
  const { sandbox } = useSandbox();
  const [asking, setAsking] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const action =
    // A goal belongs to its owner, who closes it in the app.
    account.product === "goal"
      ? null
      : role === "fraud_officer" && account.status === "active"
      ? "freeze"
      : role === "fraud_officer" && account.status === "frozen"
        ? "unfreeze"
        : // A deposit too. Only its freezing is up to the bank.
        role === "customer_service" && account.status === "active" && !account.deposit
          ? "close"
          : null;
  if (role === "customer_service" && account.status === "dormant") return <WakeAccount account={account.id} />;
  if (!action || sandbox?.code !== "ok") return null;

  async function submit(reason: string) {
    const reply =
      action === "freeze"
        ? await decide("freeze_account", { p_account: account.id, p_note: reason })
        : await send(action === "unfreeze" ? "request_unfreeze" : "request_closing", { p_account: account.id, p_reason: reason });
    setAsking(false);
    setMessage(reply.code === "ok" ? null : reply.code === "held" ? t("sentToSupervisor") : codeText(reply.code));
  }
  return (
    <div className="grid basis-full gap-2">
      {asking ? (
        <ReasonForm
          id={`reason-${account.id}`}
          label={t(`${action}Reason`)}
          hint={t(`${action}Hint`)}
          submit={t(`${action}Now`)}
          cancel={t("cancel")}
          destructive={action === "freeze"}
          onSubmit={submit}
          onCancel={() => setAsking(false)}
        />
      ) : (
        <Button variant="outline" className="justify-self-start" onClick={() => { setMessage(null); setAsking(true); }}>
          {t(action)}
        </Button>
      )}
      <p role="status" className="empty:hidden">
        {message}
      </p>
    </div>
  );
}

type Next = { at: string; id: string };

function ActivityList({ id }: { id: number }) {
  const t = useTranslations("Customers");
  const kinds = useTranslations("JournalKinds");
  const dates = useDates();
  const query = useBankPages<Activity, Next>("customer_activity", { p_id: id }, (next) => ({
    p_before_at: next.at,
    p_before_id: next.id,
  }));
  const rows = query.data?.pages.flatMap((page) => ("items" in page ? page.items : [])) ?? [];
  return (
    <Section title={t("activity")}>
      <Loaded query={{ ...query, data: query.data?.pages[0] }} page="customers">
        {() =>
          rows.length === 0 ? (
            <p className="text-muted-foreground">{t("noActivity")}</p>
          ) : (
            <Panel className="overflow-hidden">
              <ul>
                {rows.map((row) => {
                  const content = (
                    <>
                      <span className="grid min-w-0">
                        <span className="truncate font-semibold">{row.party ?? kinds(row.kind)}</span>
                        <span className="text-xs text-muted-foreground">
                          {row.party ? (
                            <>
                              {kinds(row.kind)}
                              {row.note ? `, ${row.note}` : ""}
                              <br />
                            </>
                          ) : null}
                          {dates.date(row.day)}, {dates.time(row.at)}
                        </span>
                      </span>
                      <span className="grid shrink-0 justify-items-end gap-1">
                        <Money value={row.amount} sign={row.direction} />
                        {row.status === "completed" ? (
                          <span className="text-xs text-muted-foreground">{t(row.direction)}</span>
                        ) : (
                          <StatusLabel status={row.status} />
                        )}
                      </span>
                    </>
                  );
                  const style = "flex min-h-14 items-center justify-between gap-3 px-4 py-2";
                  // Without a journal there is no slip: the money never moved.
                  const posted = row.status === "completed" || row.status === "returned";
                  return (
                    <li key={row.id} className="border-b last:border-b-0">
                      {posted ? (
                        <Link href={`/journals/${row.slip}`} className={`${style} -outline-offset-2 transition-colors hover:bg-primary-subtle`}>
                          {content}
                        </Link>
                      ) : (
                        <div className={style}>{content}</div>
                      )}
                    </li>
                  );
                })}
              </ul>
              <MoreButton query={query} />
            </Panel>
          )
        }
      </Loaded>
    </Section>
  );
}

const otherEvents = {
  "customer.registered": "event_registered",
  "pin.locked": "event_pin",
  "pin.changed": "event_pin_changed",
  "pin.reset": "event_pin_reset",
  "device.added": "event_device",
  "device.removed": "event_device_removed",
  "card.blocked": "event_card_blocked",
  "card.unblocked": "event_card_unblocked",
  "card.limits": "event_card_limits",
  "limit.changed": "event_limit",
  "loan.applied": "event_loan_applied",
  "loan.cancelled": "event_loan_cancelled",
  "loan.rejected": "event_loan_rejected",
  "loan.paid_out": "event_loan_paid_out",
  "loan.finished": "event_loan_finished",
  "loan.written_off": "event_loan_written_off",
} as const;

function History({ customer }: { customer: Customer }) {
  const t = useTranslations("Customers");
  const statuses = useTranslations("Status");
  const product = useProductText();
  const dates = useDates();
  const person = usePersonText();
  if (customer.history.length === 0) return null;
  return (
    <Section title={t("history")}>
      <Panel>
        <ol>
          {customer.history.map((event) => {
            const { after, account } = event;
            const number = account ?? "";
            const what =
              event.action === "account.status"
                ? t("event_status", { number, status: statuses(after?.status ?? "active") })
                : event.action === "account.opened"
                  ? t("event_opened", { number, product: product(after?.product ?? "savings") })
                  : t(otherEvents[event.action]);
            return (
              <li key={event.id} className="grid gap-1 border-b p-4 last:border-b-0">
                <p className="wrap-break-word">{what}</p>
                {after?.reason ? <p className="text-muted-foreground">{after.reason}</p> : null}
                <p className="text-xs text-muted-foreground">
                  {person(event.by)}
                  <br />
                  {dates.dateTime(event.at)}
                </p>
              </li>
            );
          })}
        </ol>
      </Panel>
    </Section>
  );
}
