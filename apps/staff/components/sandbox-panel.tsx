"use client";

import { useFormatter, useTranslations } from "next-intl";
import { DemoCode } from "@/components/demo-code";
import { PersonList } from "@/components/person-list";
import { useSandbox } from "@/components/sandbox-provider";
import { SandboxReset } from "@/components/sandbox-reset";

export function SandboxPanel() {
  const t = useTranslations("Sandbox");
  const format = useFormatter();
  const { sandbox } = useSandbox();
  if (sandbox?.code !== "ok") return null;
  return (
    <div className="grid max-w-2xl gap-8">
      <div className="grid gap-3">
        <h1 className="text-xl font-semibold">{t("title")}</h1>
        <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-1">
          <dt className="text-muted-foreground">{t("businessDate")}</dt>
          <dd>
            {/* A plain date: noon in Jakarta keeps it on the same day everywhere. */}
            {format.dateTime(new Date(`${sandbox.businessDate}T12:00:00+07:00`), { dateStyle: "long" })}
          </dd>
          <dt className="text-muted-foreground">{t("expires")}</dt>
          <dd>
            {format.dateTime(new Date(sandbox.expiresAt), { dateStyle: "long", timeStyle: "short" })}
          </dd>
        </dl>
      </div>
      <section className="grid gap-3">
        <h2 className="text-base font-semibold">{t("change")}</h2>
        <PersonList staff={sandbox.staff} selected={sandbox.person?.id} />
      </section>
      <section className="grid gap-3">
        <h2 className="text-base font-semibold">{t("phoneTitle")}</h2>
        <p className="text-muted-foreground">{t("phoneBody")}</p>
        <DemoCode />
        {/* Leaves the frame when this page is already part of that view. */}
        <a href="/demo" target="_top" className="flex min-h-11 items-center justify-self-start font-semibold text-primary underline-offset-4 hover:underline">
          {t("sideBySide")}
        </a>
      </section>
      <section className="grid gap-3">
        <h2 className="text-base font-semibold">{t("resetTitle")}</h2>
        <p className="text-muted-foreground">{t("resetBody")}</p>
        <SandboxReset />
      </section>
    </div>
  );
}
