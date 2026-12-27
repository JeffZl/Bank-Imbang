"use client";

import { createContext, useCallback, useContext, useEffect, useMemo, useState } from "react";
import type { SandboxState } from "@/lib/sandbox";
import { SessionError, type SessionProblem } from "@/lib/session";
import { callApi, connectOnce } from "@/lib/supabase-browser";

type Value = {
  session: "connecting" | "ready" | SessionProblem;
  /** Null until the first answer. */
  sandbox: SandboxState | null;
  /** Loads the sandbox again, for example after choosing another person. */
  refresh: () => Promise<void>;
  /** Signs in again after a problem. */
  retry: () => void;
};

const SandboxContext = createContext<Value | null>(null);

export function useSandbox(): Value {
  const value = useContext(SandboxContext);
  if (!value) throw new Error("useSandbox needs a SandboxProvider");
  return value;
}

async function load(): Promise<{ session: Value["session"]; sandbox: SandboxState | null }> {
  try {
    await connectOnce();
  } catch (error) {
    return { session: error instanceof SessionError ? error.problem : "failed", sandbox: null };
  }
  const state = await callApi("session_state");
  if (state.code !== "ok" && state.code !== "no_sandbox") {
    return { session: navigator.onLine ? "failed" : "offline", sandbox: null };
  }
  return { session: "ready", sandbox: state as SandboxState };
}

/** Signs the visitor in and keeps track of their sandbox and chosen person. */
export function SandboxProvider({ children }: { children: React.ReactNode }) {
  const [state, setState] = useState<Pick<Value, "session" | "sandbox">>({
    session: "connecting",
    sandbox: null,
  });

  const refresh = useCallback(async () => setState(await load()), []);
  const retry = useCallback(() => {
    setState({ session: "connecting", sandbox: null });
    void refresh();
  }, [refresh]);

  useEffect(() => {
    let active = true;
    void load().then((next) => active && setState(next));
    return () => {
      active = false;
    };
  }, []);

  // Try again by itself when a lost connection returns.
  useEffect(() => {
    if (state.session !== "offline") return;
    window.addEventListener("online", retry);
    return () => window.removeEventListener("online", retry);
  }, [state.session, retry]);

  const value = useMemo(() => ({ ...state, refresh, retry }), [state, refresh, retry]);
  return <SandboxContext value={value}>{children}</SandboxContext>;
}
