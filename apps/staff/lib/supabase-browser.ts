import { createBrowserClient } from "@supabase/ssr";
import type { Database } from "@/lib/database.types";
import type { Reply } from "@/lib/sandbox";
import { connect, SessionError, type SessionBackend } from "@/lib/session";

type Api = Database["api"]["Functions"];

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
  name: Exclude<keyof Api, "whoami">,
  args?: Record<string, string | number>,
): Promise<Reply<T>> {
  try {
    const { data, error } = await getClient().rpc(name, args as never);
    if (error || data === null) return { code: "failed" };
    return data as unknown as Reply<T>;
  } catch {
    return { code: "failed" };
  }
}
