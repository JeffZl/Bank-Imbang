import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { ReportsPage } from "@/components/bank/reports-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Ledger"))("reports") };
}

export default function Page() {
  return <ReportsPage />;
}
