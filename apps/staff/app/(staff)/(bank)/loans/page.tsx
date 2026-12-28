import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { LoansPage } from "@/components/bank/loans-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("loans") };
}

export default function Page() {
  return <LoansPage />;
}
