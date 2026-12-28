import { test as base, type WebSocketRoute } from "@playwright/test";
import { bankAnswers } from "./bank-data";

export { expect } from "@playwright/test";

const roles = ["customer_service", "teller", "supervisor", "fraud_officer", "loan_officer", "finance", "operations", "auditor"];
const staff = roles.map((role, i) => ({ id: i + 1, name: `Pegawai ${i + 1}`, role }));

type Server = {
  signIn: "ok" | "rate_limited";
  /** Whether the visitor already has a sandbox. */
  sandbox: boolean;
  /** The chosen staff member's ID. */
  person: number | null;
  /** Answers start_sandbox with this instead of creating one. */
  full: boolean;
  /** Called for a function before the usual answer. Null loses the connection, undefined falls through. */
  answer: (name: string, args: Record<string, unknown>) => object | null | undefined;
  /** Every call to the bank, in order. */
  calls: { name: string; args: Record<string, unknown> }[];
  /** Sends a live update to every open page. */
  push: (payload: object) => void;
};

const userId = "00000000-0000-4000-8000-000000000001";
const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString("base64url");

/**
 * Answers sign-in locally. These tests are about the website, and real sign-ins
 * would fill the project with visitors and use up its hourly limit.
 */
export const test = base.extend<{ server: Server }>({
  server: [
    async ({ context }, use) => {
      const sockets: { ws: WebSocketRoute; topic: string; array: boolean }[] = [];
      const server: Server = {
        signIn: "ok",
        sandbox: true,
        person: 2,
        full: false,
        answer: () => undefined,
        calls: [],
        push(payload) {
          const body = { type: "broadcast", event: "request", payload };
          for (const { ws, topic, array } of sockets) {
            ws.send(JSON.stringify(array ? [null, null, topic, "broadcast", body] : { topic, event: "broadcast", payload: body, ref: null }));
          }
        },
      };
      // Live updates, without the real project. It speaks both message formats.
      await context.routeWebSocket(/\/realtime\/v1\/websocket/, (ws) => {
        ws.onMessage((raw) => {
          const message = JSON.parse(String(raw));
          const array = Array.isArray(message);
          const [joinRef, ref, topic, event] = array
            ? message
            : [message.join_ref, message.ref, message.topic, message.event];
          const payload = { status: "ok", response: event === "phx_join" ? { postgres_changes: [] } : {} };
          if (event === "phx_join") sockets.push({ ws, topic, array });
          ws.send(JSON.stringify(array ? [joinRef, ref, topic, "phx_reply", payload] : { topic, event: "phx_reply", payload, ref, join_ref: joinRef }));
        });
      });
      await context.route("**/auth/v1/signup*", (route) => {
        if (server.signIn === "rate_limited") {
          return route.fulfill({ status: 429, json: { code: "over_request_rate_limit" } });
        }
        const expires = Math.floor(Date.now() / 1000) + 3600;
        const claims = { sub: userId, exp: expires, role: "authenticated", is_anonymous: true };
        return route.fulfill({
          json: {
            access_token: `${encode({ alg: "HS256", typ: "JWT" })}.${encode(claims)}.c2ln`,
            token_type: "bearer",
            expires_in: 3600,
            expires_at: expires,
            refresh_token: "refresh",
            user: { id: userId, aud: "authenticated", is_anonymous: true },
          },
        });
      });
      await context.route("**/rest/v1/rpc/whoami*", (route) =>
        route.fulfill({ json: [{ user_id: userId, is_anonymous: true }] }),
      );
      const answers: Record<string, (args: { p_id?: number }) => object> = {
        session_state: () =>
          server.sandbox
            ? {
                code: "ok",
                businessDate: "2026-01-15",
                expiresAt: "2026-01-16T03:42:00Z",
                channel: server.person ? `bank:a:role:${roles[server.person - 1]}` : null,
                person: staff.filter((s) => s.id === server.person).map((s) => ({ kind: "staff", ...s }))[0] ?? null,
                customers: [],
                staff,
              }
            : { code: "no_sandbox" },
        start_sandbox: () => {
          if (server.full) return { code: "full", freeAt: "2026-01-15T07:30:00Z" };
          server.sandbox = true;
          return { code: "ok" };
        },
        choose_person: ({ p_id }) => {
          server.person = p_id ?? null;
          return { code: "ok" };
        },
        create_demo_code: () => ({ code: "ok", demoCode: "K7PM4X", expiresAt: "2026-01-15T03:57:00Z" }),
        reset_sandbox: () => ({ code: "ok" }),
      };
      await context.route(/\/rest\/v1\/rpc\/(?!whoami)\w+/, (route) => {
        const name = new URL(route.request().url()).pathname.split("/").at(-1)!;
        const args = route.request().postDataJSON() ?? {};
        server.calls.push({ name, args });
        const special = server.answer(name, args);
        if (special === null) return route.abort("connectionreset");
        const role = roles[(server.person ?? 1) - 1];
        const answer = answers[name] ?? bankAnswers(role)[name];
        return route.fulfill({ json: special ?? answer?.(args) ?? { code: "not_allowed" } });
      });
      await use(server);
    },
    { auto: true },
  ],
});
