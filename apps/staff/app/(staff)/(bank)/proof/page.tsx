import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { ProofPage } from "@/components/bank/proof-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("proof") };
}

export default function Page() {
  return <ProofPage />;
}
