import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { JournalSlip } from "@/components/bank/journal-slip";
import { Page as BankPage } from "@/components/bank/page";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Journal"))("title") };
}

export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const t = await getTranslations("Journal");
  return (
    <BankPage title={t("title")}>
      <div className="max-w-3xl">
        <JournalSlip id={id} />
      </div>
    </BankPage>
  );
}
