import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { FraudPage } from "@/components/bank/fraud-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("fraud") };
}

export default function Page() {
  return <FraudPage />;
}
