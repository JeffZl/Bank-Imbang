"use client";

import { PlugZap } from "lucide-react";
import { useTranslations } from "next-intl";
import { useEffect, useState } from "react";
import { Button } from "@/components/ui/button";
import type { SessionProblem } from "@/lib/session";
import { connectOnce } from "@/lib/supabase-browser";

/** Signs the visitor in, and says so only when that does not work. */
export function SessionNotice() {
  const t = useTranslations("Session");
  const [state, setState] = useState<"connecting" | "ready" | SessionProblem>("connecting");
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let active = true;
    connectOnce().then(
      () => active && setState("ready"),
      (error) => active && setState(error.problem),
    );
    return () => {
      active = false;
    };
  }, [attempt]);

  // The offline banner already covers a lost connection. Try again when it returns.
  useEffect(() => {
    if (state !== "offline") return;
    const retry = () => setAttempt((n) => n + 1);
    window.addEventListener("online", retry);
    return () => window.removeEventListener("online", retry);
  }, [state]);

  const failed = state === "failed" || state === "rate_limited" || state === "unconfigured";
  return (
    <div role="status" data-session={state}>
      {failed ? (
        <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 bg-destructive-subtle px-4 py-2 text-destructive">
          <p className="flex min-w-0 items-center gap-2">
            <PlugZap className="size-4 shrink-0" aria-hidden />
            {t(state)}
          </p>
          {state === "unconfigured" ? null : (
            <Button
              variant="outline"
              onClick={() => {
                setState("connecting");
                setAttempt((n) => n + 1);
              }}
            >
              {t("retry")}
            </Button>
          )}
        </div>
      ) : null}
    </div>
  );
}
