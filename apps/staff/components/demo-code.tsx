"use client";

import { useFormatter, useTranslations } from "next-intl";
import { useState } from "react";
import { encode } from "uqr";
import { useSandbox } from "@/components/sandbox-provider";
import { Button } from "@/components/ui/button";
import { demoCodeText } from "@/lib/sandbox";
import { callApi } from "@/lib/supabase-browser";

/** A short-lived code that lets the customer app join this sandbox. */
export function DemoCode() {
  const t = useTranslations("Sandbox");
  const format = useFormatter();
  const { refresh } = useSandbox();
  const [pending, setPending] = useState(false);
  const [failed, setFailed] = useState(false);
  const [code, setCode] = useState<{ demoCode: string; expiresAt: string } | null>(null);

  async function create() {
    setPending(true);
    setFailed(false);
    const reply = await callApi<{ demoCode: string; expiresAt: string }>("create_demo_code");
    if ("demoCode" in reply) setCode(reply);
    else if (reply.code === "no_sandbox") await refresh();
    else setFailed(true);
    setPending(false);
  }

  return (
    <div className="grid justify-items-start gap-4">
      {code ? (
        <div className="flex flex-wrap items-center gap-6">
          <QrCode text={demoCodeText(code.demoCode)} label={t("codeQr", { code: code.demoCode })} />
          <div className="grid gap-1">
            <p className="text-xs text-muted-foreground">{t("codeLabel")}</p>
            <p className="text-xl font-bold tracking-widest" data-testid="demo-code">
              {code.demoCode}
            </p>
            <p className="text-xs text-muted-foreground">
              {t("codeExpires", {
                time: format.dateTime(new Date(code.expiresAt), { hour: "2-digit", minute: "2-digit" }),
              })}
            </p>
          </div>
        </div>
      ) : null}
      <Button variant="outline" disabled={pending} onClick={() => void create()}>
        {pending ? t("creatingCode") : code ? t("newCode") : t("createCode")}
      </Button>
      <p role="status" className="text-destructive">
        {failed ? t("failed") : null}
      </p>
    </div>
  );
}

function QrCode({ text, label }: { text: string; label: string }) {
  const { data, size } = encode(text, { border: 2 });
  const path = data
    .flatMap((row, y) => row.map((dark, x) => (dark ? `M${x} ${y}h1v1h-1z` : "")))
    .join("");
  return (
    <svg
      viewBox={`0 0 ${size} ${size}`}
      role="img"
      aria-label={label}
      shapeRendering="crispEdges"
      className="size-40 rounded-md border bg-code-light text-code-dark"
    >
      <path d={path} fill="currentColor" />
    </svg>
  );
}
