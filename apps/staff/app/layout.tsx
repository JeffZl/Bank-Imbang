import type { Metadata } from "next";
import localFont from "next/font/local";
import { cookies } from "next/headers";
import { NextIntlClientProvider } from "next-intl";
import { getLocale, getTranslations } from "next-intl/server";
import { htmlLang, isTheme, themeCookie } from "@/i18n/config";
// Split into small files that the browser fetches only for the Chinese text on a page.
import "@fontsource-variable/noto-sans-sc/index.css";
import "./globals.css";

// Fonts come from npm, so a build never depends on Google's servers.
const publicSans = localFont({
  variable: "--font-public-sans",
  src: "../node_modules/@fontsource-variable/public-sans/files/public-sans-latin-wght-normal.woff2",
  weight: "100 900",
});

export async function generateMetadata(): Promise<Metadata> {
  const t = await getTranslations("App");
  return {
    title: { default: t("staffTitle"), template: `%s | ${t("name")}` },
    description: t("simulationNotice"),
  };
}

export default async function RootLayout({ children }: { children: React.ReactNode }) {
  const locale = await getLocale();
  const theme = (await cookies()).get(themeCookie)?.value;
  return (
    <html
      lang={htmlLang[locale]}
      data-theme={isTheme(theme) && theme !== "system" ? theme : undefined}
      className={`${publicSans.variable} antialiased`}
    >
      <body>
        <NextIntlClientProvider>{children}</NextIntlClientProvider>
      </body>
    </html>
  );
}
