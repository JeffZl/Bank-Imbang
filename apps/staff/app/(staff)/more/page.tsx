import type { Metadata } from "next";
import { getTranslations } from "next-intl/server";
import { MoreLinks } from "@/components/more-links";
import { Preferences } from "@/components/preferences";
import { getTheme } from "@/lib/theme";

export async function generateMetadata(): Promise<Metadata> {
  return { title: (await getTranslations("Navigation"))("more") };
}

export default async function Page() {
  const [nav, app, theme] = await Promise.all([
    getTranslations("Navigation"),
    getTranslations("App"),
    getTheme(),
  ]);
  return (
    <div className="grid max-w-md gap-6">
      <h1 className="text-xl font-semibold">{nav("more")}</h1>
      <MoreLinks />
      <Preferences theme={theme} />
      <p className="text-muted-foreground">{app("simulationNotice")}</p>
    </div>
  );
}
