"use client";

import { useTranslations } from "next-intl";
import { useState } from "react";
import { useSandbox } from "@/components/sandbox-provider";
import { Button } from "@/components/ui/button";
import { callApi } from "@/lib/supabase-browser";

/** Replaces the sandbox with a fresh copy, after a second tap. */
export function SandboxReset() {
  const t = useTranslations("Sandbox");
  const { refresh } = useSandbox();
  const [step, setStep] = useState<"idle" | "confirm" | "pending" | "done" | "failed">("idle");

  async function reset() {
    setStep("pending");
    const { code } = await callApi("reset_sandbox");
    if (code === "failed") return setStep("failed");
    await refresh();
    setStep("done");
  }

  return (
    <div className="grid justify-items-start gap-3">
      {step === "confirm" || step === "pending" ? (
        <div className="flex flex-wrap gap-3">
          <Button variant="destructive" disabled={step === "pending"} onClick={() => void reset()}>
            {step === "pending" ? t("resetting") : t("resetConfirm")}
          </Button>
          <Button variant="outline" disabled={step === "pending"} onClick={() => setStep("idle")}>
            {t("cancel")}
          </Button>
        </div>
      ) : (
        <Button variant="outline" onClick={() => setStep("confirm")}>
          {t("reset")}
        </Button>
      )}
      <p role="status" className={step === "failed" ? "text-destructive" : "text-success"}>
        {step === "done" ? t("resetDone") : step === "failed" ? t("failed") : null}
      </p>
    </div>
  );
}
