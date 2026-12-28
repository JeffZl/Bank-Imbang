import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { HomePage } from "@/components/bank/home-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("tasks") };
}

export default function Page() {
  return <HomePage />;
}
