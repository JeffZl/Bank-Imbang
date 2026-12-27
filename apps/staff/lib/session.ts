export type SessionProblem = "unconfigured" | "offline" | "rate_limited" | "failed";

export class SessionError extends Error {
  constructor(readonly problem: SessionProblem) {
    super(problem);
  }
}

/** The few calls that signing in needs. Each throws a SessionError on failure. */
export type SessionBackend = {
  hasSession(): Promise<boolean>;
  signInAnonymously(): Promise<void>;
  /** The user's ID, or null when the session no longer belongs to a user. */
  whoami(): Promise<string | null>;
  /** Forgets the session on this device only. */
  forget(): Promise<void>;
};

/**
 * Reuses the saved session, or signs in anonymously. Demo users are deleted
 * with their sandbox, so a saved session can outlive its user. In that case,
 * start again once.
 */
export async function connect(backend: SessionBackend): Promise<string> {
  const returning = await backend.hasSession();
  if (!returning) await backend.signInAnonymously();

  let userId = await backend.whoami();
  if (userId === null && returning) {
    await backend.forget();
    await backend.signInAnonymously();
    userId = await backend.whoami();
  }
  if (userId === null) throw new SessionError("failed");
  return userId;
}
