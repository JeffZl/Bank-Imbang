import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { OperationsPage } from "@/components/bank/operations-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("operations") };
}

export default function Page() {
  return <OperationsPage />;
}
