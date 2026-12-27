import { useTranslations } from "next-intl";

/** Shown on every screen. The word stays the same in all languages. */
export function SimulationLabel() {
  const t = useTranslations("App");
  return (
    <span
      title={t("simulationNotice")}
      className="rounded-sm border border-waiting px-1.5 py-0.5 text-xs font-semibold text-waiting"
    >
      {t("simulation")}
      <span className="sr-only">. {t("simulationNotice")}</span>
    </span>
  );
}
