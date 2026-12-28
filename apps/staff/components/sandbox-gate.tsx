"use client";

import { useFormatter, useTranslations } from "next-intl";
import { useState } from "react";
import { MoneyProvider } from "@/components/bank/money";
import { PersonList } from "@/components/person-list";
import { useSandbox } from "@/components/sandbox-provider";
import { LoadingRows, StateMessage } from "@/components/states";
import { Button } from "@/components/ui/button";
import { callApi } from "@/lib/supabase-browser";

/** Bank pages open once the visitor has a sandbox and has chosen a staff role. */
export function SandboxGate({ children }: { children: React.ReactNode }) {
  const t = useTranslations("Sandbox");
  const states = useTranslations("States");
  const { session, sandbox } = useSandbox();

  if (session === "connecting") return <LoadingRows />;
  if (sandbox === null) {
    const kind = session === "offline" ? "offline" : "error";
    return <StateMessage kind={kind} title={states(`${kind}Title`)} body={states(`${kind}Body`)} />;
  }
  if (sandbox.code === "no_sandbox") return <StartDemo />;
  if (sandbox.person?.kind !== "staff") {
    return (
      <div className="grid max-w-2xl gap-4">
        <div className="grid gap-1">
          <h1 className="text-xl font-semibold">{t("chooseTitle")}</h1>
          <p className="text-muted-foreground">{t("chooseBody")}</p>
        </div>
        <PersonList staff={sandbox.staff} />
      </div>
    );
  }
  return <MoneyProvider>{children}</MoneyProvider>;
}

export function StartDemo() {
  const t = useTranslations("Sandbox");
  const format = useFormatter();
  const { refresh } = useSandbox();
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  async function start() {
    setPending(true);
    setMessage(null);
    const reply = await callApi("start_sandbox");
    if (reply.code === "ok") {
      await refresh();
    } else if (reply.code === "full" && "freeAt" in reply && reply.freeAt) {
      const time = format.dateTime(new Date(reply.freeAt), { hour: "2-digit", minute: "2-digit" });
      setMessage(t("full", { time }));
    } else {
      setMessage(t(reply.code === "no_template" ? "noTemplate" : "failed"));
    }
    setPending(false);
  }

  return (
    <div className="grid max-w-lg justify-items-start gap-4">
      <h1 className="text-xl font-semibold">{t("startTitle")}</h1>
      <p className="text-muted-foreground">{t("startBody")}</p>
      <Button disabled={pending} onClick={() => void start()}>
        {pending ? t("starting") : t("start")}
      </Button>
      <p role="status" className="text-destructive">
        {message}
      </p>
    </div>
  );
}
