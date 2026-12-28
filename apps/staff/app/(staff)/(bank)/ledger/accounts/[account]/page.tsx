import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { LedgerAccountPage } from "@/components/bank/ledger-pages";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Ledger"))("account") };
}

export default async function Page({ params }: { params: Promise<{ account: string }> }) {
  const { account } = await params;
  return <LedgerAccountPage account={account} />;
}
