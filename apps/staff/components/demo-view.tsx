"use client";

import { Check } from "lucide-react";
import Link from "next/link";
import { useTranslations } from "next-intl";
import { useEffect, useRef, useState } from "react";
import { BrandMark } from "@/components/brand";
import { OfflineBanner } from "@/components/offline-banner";
import { StartDemo } from "@/components/sandbox-gate";
import { useSandbox } from "@/components/sandbox-provider";
import { SessionNotice } from "@/components/session-notice";
import { SimulationLabel } from "@/components/simulation-label";
import { LoadingRows, StateMessage } from "@/components/states";
import { Button } from "@/components/ui/button";
import { callApi, listen } from "@/lib/supabase-browser";
import { cn } from "@/lib/utils";

/** Where the customer app runs. It has a fixed port during development. */
const phoneUrl =
  process.env.NEXT_PUBLIC_MOBILE_WEB_URL ||
  (process.env.NODE_ENV === "development" ? "http://localhost:5000" : "");

const steps = ["send", "approve", "slip"] as const;
type Side = "phone" | "staff";
type Ready = { code: string; channel: string | null; phone: boolean };

/** The customer app and the staff website next to each other, in one bank. */
export function DemoView() {
  const t = useTranslations("Demo");
  const states = useTranslations("States");
  const { session, sandbox, refresh } = useSandbox();
  const [ready, setReady] = useState<Ready | null>(null);
  const [failed, setFailed] = useState(false);
  const [side, setSide] = useState<Side>("phone");
  const [step, setStep] = useState(0);
  const preparing = useRef(false);

  const supervisor =
    sandbox?.code === "ok" ? sandbox.staff.find((member) => member.role === "supervisor") : undefined;

  useEffect(() => {
    if (!supervisor || ready || failed || preparing.current) return;
    // Once per visit: a second code would replace the first.
    preparing.current = true;
    void prepare(supervisor.id).then((next) => {
      preparing.current = false;
      if (next) setReady(next);
      else setFailed(true);
    });
  }, [supervisor, ready, failed]);

  const channel = ready?.channel;
  useEffect(() => {
    if (!channel) return;
    return listen(channel, (request) => {
      if (request?.status === "pending") setStep((now) => Math.max(now, 1));
      if (request?.status === "approved") setStep(2);
    });
  }, [channel]);

  let content: React.ReactNode;
  if (session === "connecting") content = <LoadingRows />;
  else if (sandbox === null || failed) {
    const kind = session === "offline" ? "offline" : "error";
    content = (
      <StateMessage
        kind={kind}
        title={states(`${kind}Title`)}
        body={states(`${kind}Body`)}
        action={
          failed ? (
            <Button variant="outline" onClick={() => void refresh().then(() => setFailed(false))}>
              {t("retry")}
            </Button>
          ) : null
        }
      />
    );
  } else if (sandbox.code === "no_sandbox") content = <StartDemo />;
  else if (!ready) content = <LoadingRows />;
  if (content) {
    return (
      <Frame>
        <main className="mx-auto w-full max-w-3xl p-4 lg:p-6">{content}</main>
      </Frame>
    );
  }

  const tab = (value: Side, name: string) => (
    <button
      type="button"
      aria-pressed={side === value}
      onClick={() => setSide(value)}
      className="min-h-11 rounded-md border border-input bg-surface px-3 aria-pressed:border-primary aria-pressed:bg-primary-subtle aria-pressed:font-semibold aria-pressed:text-primary"
    >
      {name}
    </button>
  );
  // Hidden with its size kept, so switching never restarts or reshapes an app.
  const shown = (value: Side) => (side === value ? "" : "max-md:invisible max-md:absolute max-md:inset-0");
  return (
    <Frame>
      <main className="flex min-h-0 grow flex-col gap-3 p-3 lg:p-4">
        <h1 className="sr-only">{t("title")}</h1>
        <ol aria-label={t("guide")} className="grid gap-2 md:grid-cols-3">
          {steps.map((key, i) => (
            <li
              key={key}
              aria-current={i === step ? "step" : undefined}
              className={cn(
                "flex items-start gap-3 rounded-md border bg-surface p-3",
                i === step ? "border-primary" : "text-muted-foreground max-md:hidden",
              )}
            >
              <span
                aria-hidden
                className={cn(
                  "flex size-6 shrink-0 items-center justify-center rounded-full border text-xs font-semibold",
                  i === step && "border-primary bg-primary text-primary-foreground",
                )}
              >
                {i < step ? <Check className="size-4 text-success" /> : i + 1}
              </span>
              <p>
                {i < step ? <span className="sr-only">{t("done")} </span> : null}
                {t(key)}
              </p>
            </li>
          ))}
        </ol>
        <p role="status" className="sr-only">
          {t(steps[step])}
        </p>
        <div className="grid grid-cols-2 gap-2 md:hidden">
          {tab("phone", t("phone"))}
          {tab("staff", t("staff"))}
        </div>
        <div className="relative grid min-h-0 grow gap-3 md:grid-cols-[22.5rem_minmax(0,1fr)] xl:grid-cols-[24.5rem_minmax(0,1fr)]">
          <div className={cn("h-full min-h-0", shown("phone"))}>
            {ready?.phone ? (
              <iframe
                title={t("phone")}
                src={`${phoneUrl}/#/join/${ready.code}`}
                allow="web-share; clipboard-write; camera"
                className="size-full rounded-md border bg-surface"
              />
            ) : (
              <StateMessage kind="error" title={t("phoneMissing")} body={t("phoneMissingBody")} />
            )}
          </div>
          <iframe
            title={t("staff")}
            src="/approvals"
            className={cn("size-full min-h-0 rounded-md border bg-background", shown("staff"))}
          />
        </div>
      </main>
    </Frame>
  );
}

function Frame({ children }: { children: React.ReactNode }) {
  const t = useTranslations("Demo");
  const app = useTranslations("App");
  return (
    <div className="flex h-dvh min-h-120 flex-col">
      <header className="shrink-0 border-b bg-surface">
        <div className="flex h-12 items-center gap-3 px-4">
          <span className="flex items-center gap-2 text-base font-bold">
            <BrandMark />
            <span className="max-sm:sr-only">{app("name")}</span>
          </span>
          <SimulationLabel />
          <Link href="/tasks" className="ml-auto flex min-h-11 items-center font-semibold text-primary">
            {t("leave")}
          </Link>
        </div>
        <OfflineBanner />
        <SessionNotice />
      </header>
      {children}
    </div>
  );
}

/** Becomes the supervisor, and makes a code that lets the phone join by itself. */
async function prepare(supervisor: number): Promise<Ready | null> {
  const chosen = await callApi("choose_person", { p_kind: "staff", p_id: supervisor });
  if (chosen.code !== "ok") return null;
  const [state, code, phone] = await Promise.all([
    callApi<{ channel: string | null }>("session_state"),
    callApi<{ demoCode: string }>("create_demo_code"),
    // Only tells whether anything answers there.
    phoneUrl ? fetch(phoneUrl, { mode: "no-cors" }).then(() => true, () => false) : false,
  ]);
  if (!("demoCode" in code) || !("channel" in state)) return null;
  return { code: code.demoCode, channel: state.channel, phone };
}
