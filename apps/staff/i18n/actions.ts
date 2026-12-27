"use server";

import { cookies } from "next/headers";
import { isLocale, isTheme, localeCookie, themeCookie } from "./config";

const oneYear = { maxAge: 60 * 60 * 24 * 365, sameSite: "lax", path: "/" } as const;

export async function saveLocale(value: string) {
  if (isLocale(value)) (await cookies()).set(localeCookie, value, oneYear);
}

export async function saveTheme(value: string) {
  if (isTheme(value)) (await cookies()).set(themeCookie, value, oneYear);
}
