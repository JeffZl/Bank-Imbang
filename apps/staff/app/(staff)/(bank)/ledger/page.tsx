import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { TrialBalancePage } from "@/components/bank/ledger-pages";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Ledger"))("trialBalance") };
}

export default function Page() {
  return <TrialBalancePage />;
}
