import { test as base } from "@playwright/test";

export { expect } from "@playwright/test";

type Server = { signIn: "ok" | "rate_limited" };

const userId = "00000000-0000-4000-8000-000000000001";
const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString("base64url");

/**
 * Answers sign-in locally. These tests are about the website, and real sign-ins
 * would fill the project with visitors and use up its hourly limit.
 */
export const test = base.extend<{ server: Server }>({
  server: [
    async ({ context }, use) => {
      const server: Server = { signIn: "ok" };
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
      await use(server);
    },
    { auto: true },
  ],
});
