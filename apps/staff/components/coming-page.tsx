import { useTranslations } from "next-intl";
import { StateMessage } from "@/components/states";

/** Stands in for a page that a later phase builds. */
export function ComingPage({ page }: { page: "tasks" | "customers" | "approvals" }) {
  const nav = useTranslations("Navigation");
  const t = useTranslations("States");
  return (
    <div className="grid gap-4">
      <h1 className="text-xl font-semibold">{nav(page)}</h1>
      <StateMessage kind="empty" title={t("notReadyTitle")} body={t("notReadyBody")} />
    </div>
  );
}
