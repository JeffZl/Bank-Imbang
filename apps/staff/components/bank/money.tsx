"use client";

import { useQueryClient } from "@tanstack/react-query";
import { CircleCheck, CircleX, LoaderCircle, X } from "lucide-react";
import { useTranslations } from "next-intl";
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from "react";
import { useCodeText } from "@/components/bank/text";
import { useSandbox } from "@/components/sandbox-provider";
import { Button } from "@/components/ui/button";
import type { Reply } from "@/lib/sandbox";
import { callApi, type ApiArgs, type ApiName } from "@/lib/supabase-browser";

type Saved = { key: string; channel: string };
export type MoneyReply = Reply<{ journalId?: number; requestId?: number; transferId?: number; status?: string }> & {
  journalId?: number;
  requestId?: number;
  transferId?: number;
  status?: string;
  reason?: string;
};

type Value = {
  /** True while a request has no answer yet. Nothing else may be sent. */
  busy: boolean;
  /**
   * Sends a request once and resolves with its final answer. When the answer is
   * lost, it asks the server what happened and never sends again.
   */
  send: (name: ApiName, args: ApiArgs) => Promise<MoneyReply>;
  /** For decisions: the same decision can be repeated safely until it is answered. */
  decide: (name: ApiName, args: ApiArgs) => Promise<MoneyReply>;
};

const MoneyContext = createContext<Value | null>(null);
const storageKey = "bank.pending-request";
const pause = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

export function useMoney(): Value {
  const value = useContext(MoneyContext);
  if (!value) throw new Error("useMoney needs a MoneyProvider");
  return value;
}

export function MoneyProvider({ children }: { children: React.ReactNode }) {
  const client = useQueryClient();
  const { sandbox } = useSandbox();
  const channel = sandbox?.code === "ok" ? sandbox.channel : null;
  const current = useRef(channel);
  const [busy, setBusy] = useState(false);
  const [unknown, setUnknown] = useState(false);
  /** The outcome of a request from before the page was reloaded. */
  const [late, setLate] = useState<MoneyReply | null>(null);

  useEffect(() => {
    current.current = channel;
  }, [channel]);

  /** Repeats a question that is safe to repeat, until the server answers. */
  const untilAnswered = useCallback(async (owner: string | null, ask: () => Promise<MoneyReply>) => {
    for (;;) {
      // Another role may not ask about it. Wait until this one is back.
      if (current.current === owner) {
        const reply = await ask();
        if (reply.code !== "failed") return reply;
      }
      setUnknown(true);
      await pause(2_000);
    }
  }, []);

  const finish = useCallback(() => {
    localStorage.removeItem(storageKey);
    setBusy(false);
    setUnknown(false);
    void client.invalidateQueries();
  }, [client]);

  const send = useCallback(
    async (name: ApiName, args: ApiArgs) => {
      const key = crypto.randomUUID();
      const owner = current.current;
      if (!owner) return { code: "no_person" };
      setBusy(true);
      setLate(null);
      // First on this device, then to the server. Never the other way round.
      localStorage.setItem(storageKey, JSON.stringify({ key, channel: owner } satisfies Saved));
      let reply = (await callApi(name, { p_key: key, ...args })) as MoneyReply;
      if (reply.code === "failed") {
        reply = await untilAnswered(owner, () => callApi("settle_request", { p_key: key }) as Promise<MoneyReply>);
      }
      finish();
      return reply;
    },
    [finish, untilAnswered],
  );

  const decide = useCallback(
    async (name: ApiName, args: ApiArgs) => {
      setBusy(true);
      const reply = await untilAnswered(current.current, () => callApi(name, args) as Promise<MoneyReply>);
      finish();
      return reply;
    },
    [finish, untilAnswered],
  );

  // The page was closed or reloaded before an answer came.
  useEffect(() => {
    if (!channel || busy) return;
    let saved: Saved | null = null;
    try {
      saved = JSON.parse(localStorage.getItem(storageKey) ?? "null") as Saved | null;
    } catch {
      localStorage.removeItem(storageKey);
    }
    if (saved?.channel !== channel) return;
    let active = true;
    void (async () => {
      const { key } = saved;
      const reply = await untilAnswered(channel, () => callApi("settle_request", { p_key: key }) as Promise<MoneyReply>);
      if (!active) return;
      finish();
      setLate(reply);
    })();
    return () => {
      active = false;
    };
    // Only when the person changes: a request sent from this page settles itself.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [channel]);

  const value = useMemo(() => ({ busy, send, decide }), [busy, send, decide]);
  return (
    <MoneyContext value={value}>
      <Notice unknown={unknown} late={late} onClose={() => setLate(null)} />
      {children}
    </MoneyContext>
  );
}

function Notice({ unknown, late, onClose }: { unknown: boolean; late: MoneyReply | null; onClose: () => void }) {
  const t = useTranslations("Money");
  const codeText = useCodeText();
  const done = late?.code === "ok" || late?.code === "held";
  return (
    <div role="status" className="print:hidden">
      {unknown ? (
        <div className="mb-4 flex items-start gap-3 rounded-md bg-waiting-subtle p-4 text-waiting">
          <LoaderCircle aria-hidden className="mt-0.5 size-5 shrink-0 animate-spin" />
          <div>
            <p className="font-semibold">{t("unknownTitle")}</p>
            <p>{t("unknownBody")}</p>
          </div>
        </div>
      ) : late ? (
        <div
          className={`mb-4 flex items-start gap-3 rounded-md p-4 ${done ? "bg-success-subtle text-success" : "bg-destructive-subtle text-destructive"}`}
        >
          {done ? <CircleCheck aria-hidden className="mt-0.5 size-5 shrink-0" /> : <CircleX aria-hidden className="mt-0.5 size-5 shrink-0" />}
          <div className="grow">
            <p className="font-semibold">{t("lateTitle")}</p>
            <p>{late.code === "ok" ? t("lateDone") : late.code === "held" ? t("lateHeld") : codeText(late.code)}</p>
          </div>
          <Button variant="ghost" size="icon" onClick={onClose} aria-label={t("close")}>
            <X aria-hidden />
          </Button>
        </div>
      ) : null}
    </div>
  );
}
