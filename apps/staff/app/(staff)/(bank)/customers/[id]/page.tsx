import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { CustomerPage } from "@/components/bank/customer-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Customers"))("title") };
}

export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  return <CustomerPage id={Number(id) || 0} />;
}
