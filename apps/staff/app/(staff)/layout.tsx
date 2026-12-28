import Link from "next/link";
import { useTranslations } from "next-intl";
import { BankProvider } from "@/components/bank/provider";
import { BrandMark } from "@/components/brand";
import { BottomBar, Sidebar } from "@/components/navigation";
import { OfflineBanner } from "@/components/offline-banner";
import { PersonButton } from "@/components/person-button";
import { Preferences } from "@/components/preferences";
import { SandboxProvider } from "@/components/sandbox-provider";
import { SessionNotice } from "@/components/session-notice";
import { SimulationLabel } from "@/components/simulation-label";
import { getTheme } from "@/lib/theme";

export default async function StaffLayout({ children }: { children: React.ReactNode }) {
  return (
    <SandboxProvider>
      <BankProvider>
        <Shell theme={await getTheme()}>{children}</Shell>
      </BankProvider>
    </SandboxProvider>
  );
}

function Shell({
  theme,
  children,
}: {
  theme: Awaited<ReturnType<typeof getTheme>>;
  children: React.ReactNode;
}) {
  const t = useTranslations("App");
  return (
    <div className="grid min-h-dvh print:block grid-rows-[auto_1fr] md:grid-cols-[6rem_minmax(0,1fr)] lg:grid-cols-[14rem_minmax(0,1fr)]">
      <a
        href="#content"
        className="sr-only z-20 rounded-md bg-primary px-4 py-3 text-primary-foreground focus:not-sr-only focus:fixed focus:top-2 focus:left-2"
      >
        {t("skipToContent")}
      </a>
      <header className="print:hidden sticky top-0 z-10 col-span-full border-b bg-surface">
        <div className="flex h-12 items-center gap-3 px-4">
          <Link href="/tasks" className="flex min-h-11 shrink-0 items-center gap-2 text-base font-bold">
            <BrandMark />
            {/* On phones the mark stands alone, so the role beside it fits. */}
            <span className="max-sm:sr-only">{t("name")}</span>
          </Link>
          <SimulationLabel />
          <PersonButton />
        </div>
        <OfflineBanner />
        <SessionNotice />
      </header>
      <div className="hidden border-r bg-surface md:block print:hidden">
        <div className="sticky top-12 flex h-[calc(100dvh-3rem)] flex-col justify-between overflow-y-auto">
          <Sidebar />
          <Preferences theme={theme} className="p-4 max-lg:hidden" />
        </div>
      </div>
      <main id="content" className="min-w-0 p-4 max-md:pb-24 lg:p-6">
        {children}
      </main>
      <BottomBar className="fixed inset-x-0 bottom-0 z-10 md:hidden print:hidden" />
    </div>
  );
}
