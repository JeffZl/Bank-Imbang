import { expect, test } from "vitest";
import { connect, SessionError, type SessionBackend } from "../../apps/staff/lib/session";

/** `users` are the answers whoami gives, in order. */
function fake(saved: boolean, users: (string | null)[]) {
  const calls: string[] = [];
  const backend: SessionBackend = {
    hasSession: async () => saved,
    signInAnonymously: async () => void calls.push("signIn"),
    whoami: async () => users.shift() ?? null,
    forget: async () => void calls.push("forget"),
  };
  return { backend, calls };
}

test("a first visit signs in once", async () => {
  const { backend, calls } = fake(false, ["new"]);
  await expect(connect(backend)).resolves.toBe("new");
  expect(calls).toEqual(["signIn"]);
});

test("a saved session is reused without signing in", async () => {
  const { backend, calls } = fake(true, ["old"]);
  await expect(connect(backend)).resolves.toBe("old");
  expect(calls).toEqual([]);
});

test("a session whose user was deleted starts again", async () => {
  const { backend, calls } = fake(true, [null, "new"]);
  await expect(connect(backend)).resolves.toBe("new");
  expect(calls).toEqual(["forget", "signIn"]);
});

test("it never loops when the server keeps refusing", async () => {
  const { backend, calls } = fake(true, [null, null, "never reached"]);
  await expect(connect(backend)).rejects.toEqual(new SessionError("failed"));
  expect(calls).toEqual(["forget", "signIn"]);
});

test("a sign-in problem is passed on, not retried", async () => {
  const { backend, calls } = fake(false, []);
  backend.signInAnonymously = async () => {
    calls.push("signIn");
    throw new SessionError("rate_limited");
  };
  await expect(connect(backend)).rejects.toMatchObject({ problem: "rate_limited" });
  expect(calls).toEqual(["signIn"]);
});
