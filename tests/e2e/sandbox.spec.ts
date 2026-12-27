import type { Page } from "@playwright/test";
import { expect, test } from "./fixtures";

const widths = [360, 768, 1024, 1440];
const text = {
  id: { start: "Mulai demo", choose: "Pilih peran Anda", teller: "Teller", create: "Buat kode" },
  en: { start: "Start demo", choose: "Choose your role", teller: "Teller", create: "Create code" },
  zh: { start: "开始演示", choose: "选择您的角色", teller: "柜员", create: "生成代码" },
};

const setCookies = (page: Page, cookies: Record<string, string>) =>
  page.context().addCookies(
    Object.entries(cookies).map(([name, value]) => ({ name, value, url: "http://localhost:3100" })),
  );

async function expectNoSidewaysScroll(page: Page) {
  const extra = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  );
  expect(extra).toBeLessThanOrEqual(0);
}

for (const width of widths) {
  for (const [locale, t] of Object.entries(text)) {
    test(`start, choose a role, and connect a phone at ${width} px, ${locale}`, async ({ page, server }) => {
      Object.assign(server, { sandbox: false, person: null });
      await page.setViewportSize({ width, height: 900 });
      await setCookies(page, { locale, theme: width % 512 === 0 ? "dark" : "light" });
      await page.goto("/tasks");

      await expectNoSidewaysScroll(page);
      await page.getByRole("button", { name: t.start }).click();
      await expect(page.getByRole("heading", { name: t.choose })).toBeVisible();
      await expectNoSidewaysScroll(page);
      await page.getByRole("button", { name: t.teller }).click();

      // The chosen role is always in the header, and leads to the sandbox page.
      await page.getByRole("banner").getByRole("link", { name: t.teller }).click();
      await expect(page).toHaveURL(/\/sandbox$/);
      await page.getByRole("button", { name: t.create }).click();
      await expect(page.getByTestId("demo-code")).toHaveText("K7PM4X");
      await expect(page.getByRole("img", { name: /K7PM4X/ })).toBeVisible();
      await expectNoSidewaysScroll(page);
    });
  }
}

test("the longest role fits in the header of a small phone", async ({ page, server }) => {
  server.person = 4;
  await page.setViewportSize({ width: 360, height: 800 });
  await setCookies(page, { locale: "id" });
  await page.goto("/sandbox");
  const role = page.getByRole("banner").getByText("Petugas anti-penipuan");
  await expect(role).toBeVisible();
  expect(await role.evaluate((el) => el.scrollWidth - el.clientWidth)).toBeLessThanOrEqual(0);
});

test("a full demo says when a place is free", async ({ page, server }) => {
  Object.assign(server, { sandbox: false, person: null, full: true });
  await setCookies(page, { locale: "en" });
  await page.goto("/tasks");
  await page.getByRole("button", { name: "Start demo" }).click();
  // 07:30 UTC is 14:30 in Jakarta.
  await expect(page.getByText(/The next one is free at 0?2:30\sPM\./)).toBeVisible();
});

test("switching role and starting over ask for confirmation only where data is lost", async ({ page }) => {
  await setCookies(page, { locale: "en" });
  await page.goto("/sandbox");
  await page.getByRole("button", { name: /^Supervisor/ }).click();
  await expect(page.getByRole("banner").getByRole("link", { name: /Supervisor/ })).toBeVisible();

  await page.getByRole("button", { name: "Start over" }).click();
  await page.getByRole("button", { name: "Cancel" }).click();
  await page.getByRole("button", { name: "Start over" }).click();
  await page.getByRole("button", { name: "Delete and start over" }).click();
  await expect(page.getByText("Your fresh copy is ready.")).toBeVisible();
});

test("the whole start can be done with the keyboard", async ({ page, server }) => {
  Object.assign(server, { sandbox: false, person: null });
  await setCookies(page, { locale: "en" });
  await page.goto("/tasks");
  await page.getByRole("button", { name: "Start demo" }).press("Enter");
  await page.getByRole("button", { name: /^Teller/ }).press("Enter");
  await expect(page.getByRole("banner").getByRole("link", { name: /Teller/ })).toBeVisible();
});
