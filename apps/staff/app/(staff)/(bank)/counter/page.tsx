import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { CounterPage } from "@/components/bank/counter-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("counter") };
}

export default function Page() {
  return <CounterPage />;
}
