import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { CashPage } from "@/components/bank/cash-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("cash") };
}

export default function Page() {
  return <CashPage />;
}
