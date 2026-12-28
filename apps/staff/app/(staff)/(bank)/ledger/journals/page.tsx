import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { JournalsPage } from "@/components/bank/ledger-pages";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Ledger"))("journals") };
}

export default function Page() {
  return <JournalsPage />;
}
