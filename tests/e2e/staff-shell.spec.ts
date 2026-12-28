import type { Page } from "@playwright/test";
import { expect, test } from "./fixtures";

const widths = [360, 768, 1024, 1440];
const languages = { id: "Nasabah", en: "Customers", zh: "客户" };

async function choose(page: Page, cookies: { locale?: string; theme?: string }) {
  await page.context().addCookies(
    Object.entries(cookies).map(([name, value]) => ({
      name,
      value,
      url: "http://localhost:3100",
    })),
  );
}

/** Opens the preview and waits until it has replaced the loading screen. */
async function openPreview(page: Page) {
  await page.goto("/preview");
  await expect(page.locator("article")).toHaveCount(3);
  await expect(page.locator("article").last()).toBeVisible();
}

for (const width of widths) {
  for (const [locale, customers] of Object.entries(languages)) {
    for (const theme of ["light", "dark"]) {
      test(`preview fits ${width} px, ${locale}, ${theme}`, async ({ page }) => {
        const errors: string[] = [];
        page.on("pageerror", (error) => errors.push(error.message));
        page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
        await page.setViewportSize({ width, height: 900 });
        await choose(page, { locale, theme });
        await openPreview(page);

        await expect(page.getByRole("link", { name: customers }).filter({ visible: true }).first()).toBeVisible();
        await expect(page.getByText("SIMULASI", { exact: false }).first()).toBeVisible();
        await expect(page.locator("html")).toHaveAttribute("data-theme", theme);

        // Nothing may push the page sideways, and no slip text may be cut off.
        const overflow = await page.evaluate(() => ({
          page: document.documentElement.scrollWidth - document.documentElement.clientWidth,
          slips: [...document.querySelectorAll("article")].map((a) => a.scrollWidth - a.clientWidth),
        }));
        expect(overflow.page).toBeLessThanOrEqual(0);
        expect(Math.max(...overflow.slips)).toBeLessThanOrEqual(0);
        expect(errors).toEqual([]);
      });
    }
  }
}

test("language and theme can be changed and are remembered", async ({ page }) => {
  await page.setViewportSize({ width: 1440, height: 900 });
  await choose(page, { locale: "id" });
  await page.goto("/tasks");
  await page.getByLabel("Bahasa").selectOption("en");
  await expect(page.getByRole("heading", { name: "Hello, Pegawai 2" })).toBeVisible();
  await page.getByLabel("Appearance").selectOption("dark");
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
  await page.reload();
  await expect(page.getByRole("heading", { name: "Hello, Pegawai 2" })).toBeVisible();
  await expect(page.locator("html")).toHaveCSS("background-color", "rgb(23, 18, 21)");
});

test("the slip shows a broken line only when totals differ", async ({ page }) => {
  await openPreview(page);
  await expect(page.locator('article[data-balanced="true"]')).toHaveCount(2);
  await expect(page.locator('article[data-balanced="false"]')).toHaveCount(1);
});

test("phone controls are at least 44 px high", async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 800 });
  await openPreview(page);
  const heights = await page
    .locator("main button, main input, nav a")
    .filter({ visible: true })
    .evaluateAll((all) => all.map((e) => e.getBoundingClientRect().height));
  expect(heights.length).toBeGreaterThan(8);
  expect(Math.min(...heights)).toBeGreaterThanOrEqual(44);
});

test("text uses the four staff sizes: 12, 14, 16, 20", async ({ page }) => {
  await openPreview(page);
  const sizes = await page
    .locator("main *")
    .evaluateAll((all) => [...new Set(all.map((e) => getComputedStyle(e).fontSize))].sort());
  expect(sizes).toEqual(["12px", "14px", "16px", "20px"]);
});

test("losing the connection shows a notice", async ({ page, context }) => {
  await choose(page, { locale: "en" });
  await page.goto("/tasks");
  await expect(page.locator('[data-session="ready"]')).toBeAttached();
  await context.setOffline(true);
  await expect(page.getByText("No connection")).toBeVisible();
});

test("a refused sign-in is explained and can be tried again", async ({ page, server }) => {
  await choose(page, { locale: "en" });
  server.signIn = "rate_limited";
  await page.goto("/tasks");
  await expect(page.getByText("Too many new sessions from this network.")).toBeVisible();

  server.signIn = "ok";
  await page.getByRole("button", { name: "Try again" }).click();
  await expect(page.locator('[data-session="ready"]')).toBeAttached();
  await expect(page.getByText("Too many new sessions from this network.")).toBeHidden();
});
