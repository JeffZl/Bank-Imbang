"use client";

import { PlugZap } from "lucide-react";
import { useTranslations } from "next-intl";
import { useSandbox } from "@/components/sandbox-provider";
import { Button } from "@/components/ui/button";

/** Says so when signing in does not work. The offline banner covers a lost connection. */
export function SessionNotice() {
  const t = useTranslations("Session");
  const { session, retry } = useSandbox();
  const failed = session === "failed" || session === "rate_limited" || session === "unconfigured";
  return (
    <div role="status" data-session={session}>
      {failed ? (
        <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 bg-destructive-subtle px-4 py-2 text-destructive">
          <p className="flex min-w-0 items-center gap-2">
            <PlugZap className="size-4 shrink-0" aria-hidden />
            {t(session)}
          </p>
          {session === "unconfigured" ? null : (
            <Button variant="outline" onClick={retry}>
              {t("retry")}
            </Button>
          )}
        </div>
      ) : null}
    </div>
  );
}
