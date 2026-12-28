import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { DemoView } from "@/components/demo-view";
import { SandboxProvider } from "@/components/sandbox-provider";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Demo"))("title") };
}

export default function Page() {
  return (
    <SandboxProvider>
      <DemoView />
    </SandboxProvider>
  );
}
