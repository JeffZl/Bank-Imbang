import { SandboxGate } from "@/components/sandbox-gate";

export default function BankLayout({ children }: { children: React.ReactNode }) {
  return <SandboxGate>{children}</SandboxGate>;
}
