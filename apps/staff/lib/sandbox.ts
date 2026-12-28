import type { Role } from "@/lib/roles";

export type StaffMember = { id: number; name: string; role: Role };
export type Person =
  | ({ kind: "staff" } & StaffMember)
  | { kind: "customer"; id: number; name: string };

/** What `session_state` returns. */
export type SandboxState =
  | { code: "no_sandbox" }
  | {
      code: "ok";
      businessDate: string;
      expiresAt: string;
      /** The private channel with live updates for this person. */
      channel: string | null;
      person: Person | null;
      staff: StaffMember[];
    };

/** Every api function answers with a code. "failed" means no answer arrived. */
export type Reply<T = object> = ({ code: "ok" } & T) | { code: string; freeAt?: string };

/** The text inside the QR code. Deliberately not a payment code. */
export const demoCodeText = (code: string) => `IMBANG:${code}`;
