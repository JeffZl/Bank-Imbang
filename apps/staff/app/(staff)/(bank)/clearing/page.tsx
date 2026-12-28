import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { ClearingPage } from "@/components/bank/clearing-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("clearing") };
}

export default function Page() {
  return <ClearingPage />;
}
