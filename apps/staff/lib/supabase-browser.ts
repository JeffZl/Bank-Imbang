import { createBrowserClient } from "@supabase/ssr";
import type { Database } from "@/lib/database.types";
import type { Reply } from "@/lib/sandbox";
import { connect, SessionError, type SessionBackend } from "@/lib/session";

type Api = Database["api"]["Functions"];
export type ApiName = Exclude<keyof Api, "whoami">;
export type ApiArgs = Record<string, string | number | boolean | null | Record<string, number>>;

function getClient() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!url || !key) throw new SessionError("unconfigured");
  // The library keeps one client per page and returns it again.
  return createBrowserClient<Database, "api">(url, key, { db: { schema: "api" } });
}

function toProblem(error: { status?: number; code?: string }): SessionError {
  if (!navigator.onLine) return new SessionError("offline");
  if (error.status === 429 || error.code === "over_request_rate_limit") {
    return new SessionError("rate_limited");
  }
  return new SessionError("failed");
}

function createBackend(): SessionBackend {
  const supabase = getClient();
  return {
    async hasSession() {
      const { data } = await supabase.auth.getSession();
      return data.session !== null;
    },
    async signInAnonymously() {
      const { error } = await supabase.auth.signInAnonymously();
      if (error) throw toProblem(error);
    },
    async whoami() {
      const { data, error, status } = await supabase.rpc("whoami");
      // 401: the server does not accept this session, so it has no user.
      if (status === 401) return null;
      if (error) throw toProblem({ status });
      return data[0]?.user_id ?? null;
    },
    async forget() {
      await supabase.auth.signOut({ scope: "local" });
    },
  };
}

let current: Promise<string> | null = null;

/** Shared by every caller on the page, so one visit signs in only once. */
export function connectOnce(): Promise<string> {
  current ??= (async () => connect(createBackend()))().catch((error: unknown) => {
    current = null;
    throw error instanceof SessionError ? error : new SessionError("failed");
  });
  return current;
}

/** Calls an api function that answers with a code. Never throws. */
export async function callApi<T = object>(
  name: ApiName,
  args?: ApiArgs,
): Promise<Reply<T>> {
  try {
    const { data, error } = await getClient().rpc(name, args as never);
    if (error || data === null) return { code: "failed" };
    return data as unknown as Reply<T>;
  } catch {
    return { code: "failed" };
  }
}

/** An ID and a status. Details are loaded separately, with permission. */
type Message = { requestId?: number; status?: string };

/** Calls `onChange` when something happens on a private channel, and after each (re)connection. */
export function listen(channel: string, onChange: (message?: Message) => void): () => void {
  const supabase = getClient();
  let stopped = false;
  let stop = () => {};
  void supabase.realtime.setAuth().then(() => {
    if (stopped) return;
    const live = supabase
      .channel(channel, { config: { private: true } })
      .on("broadcast", { event: "*" }, ({ payload }) => onChange(payload as Message | undefined))
      .subscribe((status) => {
        // Something may have changed while nobody was listening.
        if (status === "SUBSCRIBED") onChange();
      });
    stop = () => void supabase.removeChannel(live);
  });
  return () => {
    stopped = true;
    stop();
  };
}
