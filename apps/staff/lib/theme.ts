import { cookies } from "next/headers";
import { isTheme, themeCookie, type Theme } from "@/i18n/config";

export async function getTheme(): Promise<Theme> {
  const value = (await cookies()).get(themeCookie)?.value;
  return isTheme(value) ? value : "system";
}
