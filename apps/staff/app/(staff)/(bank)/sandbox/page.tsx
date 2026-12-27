import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { SandboxPanel } from "@/components/sandbox-panel";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Sandbox"))("title") };
}

export default function Page() {
  return <SandboxPanel />;
}
