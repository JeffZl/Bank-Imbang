import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { ComingPage } from "@/components/coming-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("approvals") };
}

export default function Page() {
  return <ComingPage page="approvals" />;
}
