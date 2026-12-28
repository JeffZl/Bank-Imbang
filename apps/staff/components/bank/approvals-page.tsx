"use client";

import { ArrowLeft } from "lucide-react";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useTranslations } from "next-intl";
import { Loaded, MoreButton, Page, Panel } from "@/components/bank/page";
import { RequestDetail, RequestList } from "@/components/bank/requests";
import { useDates } from "@/components/bank/text";
import { useBankPages } from "@/components/bank/use-bank";
import { StateMessage } from "@/components/states";
import { Button } from "@/components/ui/button";
import type { BankRequest } from "@/lib/bank";
import type { Reply } from "@/lib/sandbox";
import { cn } from "@/lib/utils";

type Answer = { items: BankRequest[]; next: number | null; canDecide: boolean; at: string };

const useRequests = (waiting: boolean) =>
  useBankPages<BankRequest, number, { canDecide: boolean; at: string }>("approvals", { p_waiting: waiting }, (next) => ({
    p_before: next,
  }));

export function ApprovalsPage() {
  const t = useTranslations("Requests");
  const nav = useTranslations("Navigation");
  const dates = useDates();
  const params = useSearchParams();
  const done = params.get("view") === "done";
  const id = Number(params.get("id")) || undefined;
  const waiting = useRequests(true);
  const decided = useRequests(false);
  const query = done ? decided : waiting;
  const all = (q: typeof waiting) => q.data?.pages.flatMap((page) => ("items" in page ? page.items : [])) ?? [];
  // After a decision the request moves to the other list and stays open here.
  const selected = [...all(waiting), ...all(decided)].find((request) => request.id === id);

  const tab = (view: "waiting" | "done") => (
    <Link
      href={view === "done" ? "/approvals?view=done" : "/approvals"}
      aria-current={(view === "done") === done ? "page" : undefined}
      className="flex min-h-11 items-center border-b-2 border-transparent px-3 text-muted-foreground aria-[current=page]:border-primary aria-[current=page]:font-semibold aria-[current=page]:text-primary lg:min-h-9"
    >
      {t(view === "done" ? "tabDone" : "tabWaiting")}
    </Link>
  );

  return (
    <Page title={nav("approvals")}>
      <div className="grid grid-cols-1 items-start gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,26rem)]">
        <div className={cn("grid grid-cols-1 gap-4", selected && "max-lg:hidden")}>
          <nav aria-label={nav("approvals")} className="flex gap-2 border-b">
            {tab("waiting")}
            {tab("done")}
          </nav>
          <Loaded
            page="approvals"
            query={{ ...query, data: query.data?.pages[0] as Reply<Answer> | undefined }}
          >
            {(first) => (
              <>
                {all(query).length === 0 ? (
                  <StateMessage kind="empty" title={t(done ? "emptyDone" : "emptyTitle")} body={t("emptyBody")} />
                ) : (
                  <Panel className="overflow-hidden">
                    <RequestList requests={all(query)} selected={id} done={done} />
                    <MoreButton query={query} />
                  </Panel>
                )}
                <p className="text-xs text-muted-foreground">{t("live", { time: dates.time(first.at) })}</p>
              </>
            )}
          </Loaded>
        </div>
        {selected ? (
          <div className="grid grid-cols-1 gap-3 lg:sticky lg:top-18">
            <Button variant="ghost" className="-ml-3 justify-self-start lg:hidden" asChild>
              <Link href={done ? "/approvals?view=done" : "/approvals"}>
                <ArrowLeft aria-hidden />
                {t("backToList")}
              </Link>
            </Button>
            <RequestDetail
              request={selected}
              canDecide={Boolean((waiting.data?.pages[0] as Partial<Answer> | undefined)?.canDecide)}
            />
          </div>
        ) : (
          <p className="text-muted-foreground max-lg:hidden">{t("chooseOne")}</p>
        )}
      </div>
    </Page>
  );
}
