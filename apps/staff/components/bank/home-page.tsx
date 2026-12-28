"use client";

import Link from "next/link";
import { useTranslations } from "next-intl";
import { Loaded, Page, Panel, Section } from "@/components/bank/page";
import { RequestList } from "@/components/bank/requests";
import { ApplicationList } from "@/components/bank/loans-page";
import { Items } from "@/components/bank/clearing-page";
import { CaseList } from "@/components/bank/fraud-page";
import { Money, useDates, useProductText } from "@/components/bank/text";
import { useBank } from "@/components/bank/use-bank";
import { useSandbox } from "@/components/sandbox-provider";
import { StateMessage } from "@/components/states";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import type { AccountRef, StaffHome } from "@/lib/bank";

/** What waits for this person comes first. No charts. */
export function HomePage() {
  const t = useTranslations("Home");
  const query = useBank<StaffHome>("staff_home", {}, { every: 60_000 });
  const { sandbox } = useSandbox();
  const name = sandbox?.code === "ok" ? sandbox.person?.name : "";
  return (
    <Page title={t("title", { name: name ?? "" })}>
      <Loaded query={query} page="approvals">
        {(home) => (
          <div className="grid max-w-3xl grid-cols-1 gap-8">
            {home.cases ? (
              <Section
                title={t("openCases", { count: home.openCases ?? 0 })}
                action={
                  <Button variant="ghost" asChild>
                    <Link href="/fraud">{t("seeAll")}</Link>
                  </Button>
                }
              >
                {home.cases.length === 0 ? (
                  <StateMessage kind="empty" title={t("noCases")} body={t("noCasesBody")} />
                ) : (
                  <Panel className="overflow-hidden">
                    <CaseList cases={home.cases} />
                  </Panel>
                )}
              </Section>
            ) : null}
            {home.applications ? (
              <Section
                title={t("applications", { count: home.toReview ?? 0 })}
                action={
                  <Button variant="ghost" asChild>
                    <Link href="/loans">{t("seeAll")}</Link>
                  </Button>
                }
              >
                {home.applications.length === 0 ? (
                  <StateMessage kind="empty" title={t("noApplications")} body={t("noApplicationsBody")} />
                ) : (
                  <Panel className="overflow-hidden">
                    <ApplicationList applications={home.applications} />
                  </Panel>
                )}
              </Section>
            ) : null}
            {home.requests && (home.requests.length > 0 || !(home.cases || home.applications)) ? <Waiting home={home} /> : null}
            {home.role === "teller" ? <DrawerSummary home={home} /> : null}
            {home.role === "supervisor" || home.role === "auditor" ? (
              <Line text={t("openDrawers", { count: home.openDrawers ?? 0 })} href="/cash" action={t("openCash")} />
            ) : null}
            {home.role === "finance" ? (
              <Line text={t("journalsToday", { count: home.journalsToday ?? 0 })} href="/ledger" action={t("openLedger")} />
            ) : null}
            {home.newAccounts ? (
              <Section
                title={t("newAccounts")}
                action={
                  <Button asChild>
                    <Link href="/customers/new">{t("register")}</Link>
                  </Button>
                }
              >
                <Accounts accounts={home.newAccounts} empty={t("noNewAccounts")} />
              </Section>
            ) : null}
            {home.frozen ? (
              <Section title={t("frozen")}>
                <Accounts accounts={home.frozen} empty={t("noFrozen")} />
              </Section>
            ) : null}
            {home.stuck ? (
              <Section title={t("stuck", { count: home.stuck.length })}>
                {home.stuck.length === 0 ? (
                  <StateMessage kind="empty" title={t("noStuck")} body={t("noStuckBody")} />
                ) : (
                  <Items items={home.stuck} canAsk />
                )}
              </Section>
            ) : null}
            {home.waitingForBatch !== undefined ? (
              <Line text={t("waitingForBatch", { count: home.waitingForBatch })} href="/clearing" action={t("openClearing")} />
            ) : null}
            {home.schedulesDue !== undefined ? (
              <Line text={t("schedulesDue", { count: home.schedulesDue })} href="/operations" action={t("openOperations")} />
            ) : null}
            {home.overdueLoans !== undefined ? (
              <Line text={t("overdueLoans", { count: home.overdueLoans })} href="/loans?view=overdue" action={t("openLoans")} />
            ) : null}
          </div>
        )}
      </Loaded>
    </Page>
  );
}

function Waiting({ home }: { home: StaffHome }) {
  const t = useTranslations("Home");
  const mine = home.role !== "supervisor";
  const requests = home.requests ?? [];
  return (
    <Section
      title={mine ? t("mine") : t("waiting", { count: home.waiting ?? 0 })}
      action={
        requests.length > 0 ? (
          <Button variant="ghost" asChild>
            <Link href="/approvals">{t("seeAll")}</Link>
          </Button>
        ) : null
      }
    >
      {requests.length === 0 ? (
        <StateMessage kind="empty" title={mine ? t("noneMine") : t("noneWaiting")} body={mine ? t("noneMineBody") : t("noneWaitingBody")} />
      ) : (
        <Panel className="overflow-hidden">
          <RequestList requests={requests} />
        </Panel>
      )}
    </Section>
  );
}

function DrawerSummary({ home }: { home: StaffHome }) {
  const t = useTranslations("Home");
  const dates = useDates();
  const { drawer } = home;
  return (
    <Section title={t("drawer")}>
      <Panel className="flex flex-wrap items-center justify-between gap-4 p-4">
        {drawer ? (
          <div className="grid gap-1">
            <Money value={drawer.cash} className="text-base font-semibold" />
            <p className="text-xs text-muted-foreground">{t("drawerSince", { time: dates.time(drawer.openedAt) })}</p>
          </div>
        ) : (
          <p>{t("noDrawer")}</p>
        )}
        <div className="flex flex-wrap gap-2">
          {drawer ? (
            <Button asChild>
              <Link href="/counter">{t("openCounter")}</Link>
            </Button>
          ) : null}
          <Button variant="outline" asChild>
            <Link href="/cash">{drawer ? t("openCash") : t("openDrawer")}</Link>
          </Button>
        </div>
      </Panel>
    </Section>
  );
}

function Line({ text, href, action }: { text: string; href: string; action: string }) {
  return (
    <Panel className="flex flex-wrap items-center justify-between gap-3 py-2 pr-2 pl-4">
      <p>{text}</p>
      <Button variant="ghost" asChild>
        <Link href={href}>{action}</Link>
      </Button>
    </Panel>
  );
}

function Accounts({ accounts, empty }: { accounts: AccountRef[]; empty: string }) {
  const product = useProductText();
  if (accounts.length === 0) return <p className="text-muted-foreground">{empty}</p>;
  return (
    <Panel className="overflow-hidden">
      <ul>
        {accounts.map((account) => (
          <li key={account.id} className="border-b last:border-b-0">
            <Link
              href={`/customers/${account.customerId}`}
              className="flex min-h-14 items-center justify-between gap-3 px-4 py-2 -outline-offset-2 transition-colors hover:bg-primary-subtle"
            >
              <span className="grid min-w-0">
                <span className="truncate font-semibold">{account.name}</span>
                <span className="text-xs text-muted-foreground tabular-nums">
                  {product(account.product)} {account.number}
                </span>
              </span>
              <StatusLabel status={account.status === "pending" ? "pending" : account.status} />
            </Link>
          </li>
        ))}
      </ul>
    </Panel>
  );
}
