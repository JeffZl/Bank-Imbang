"use client";

import { useTranslations } from "next-intl";
import { StateMessage } from "@/components/states";
import { Button } from "@/components/ui/button";

export default function ErrorPage({ retry }: { error: unknown; retry: () => void }) {
  const t = useTranslations("States");
  return (
    <StateMessage
      kind="error"
      title={t("errorTitle")}
      body={t("errorBody")}
      action={<Button onClick={() => retry()}>{t("retry")}</Button>}
    />
  );
}
