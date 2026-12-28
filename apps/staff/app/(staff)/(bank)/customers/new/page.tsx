import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { RegisterPage } from "@/components/bank/customers-page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Customers"))("registerTitle") };
}

export default function Page() {
  return <RegisterPage />;
}
