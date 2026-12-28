import type { Page } from "@playwright/test";
import { request } from "./bank-data";
import { expect, test } from "./fixtures";

const setCookies = (page: Page, cookies: Record<string, string>) =>
  page.context().addCookies(
    Object.entries(cookies).map(([name, value]) => ({ name, value, url: "http://localhost:3100" })),
  );

const person = { service: 1, teller: 2, supervisor: 3, fraud: 4, finance: 6, operations: 7, auditor: 8 };
const pages: [number, string][] = [
  [person.service, "/tasks"],
  [person.service, "/customers"],
  [person.service, "/customers/1"],
  [person.service, "/customers/new"],
  [person.teller, "/tasks"],
  [person.teller, "/counter"],
  [person.teller, "/cash"],
  [person.supervisor, "/tasks"],
  [person.supervisor, "/approvals"],
  [person.supervisor, "/approvals?id=1"],
  [person.supervisor, "/approvals?view=done&id=10"],
  [person.supervisor, "/cash"],
  [person.fraud, "/tasks"],
  [person.finance, "/tasks"],
  [person.finance, "/ledger"],
  [person.finance, "/ledger/journals"],
  [person.finance, "/ledger/accounts/1020"],
  [person.finance, "/journals/1"],
  [person.operations, "/tasks"],
  // Not for this role: it says so and offers to switch.
  [person.operations, "/counter"],
  [person.auditor, "/more"],
];

for (const width of [360, 768, 1024, 1440]) {
  for (const locale of ["id", "en", "zh"]) {
    for (const theme of ["light", "dark"]) {
      test(`bank pages fit ${width} px, ${locale}, ${theme}`, async ({ page, server }) => {
        test.slow();
        const errors: string[] = [];
        page.on("pageerror", (error) => errors.push(error.message));
        page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
        await page.setViewportSize({ width, height: 900 });
        await setCookies(page, { locale, theme });
        for (const [id, path] of pages) {
          server.person = id;
          await page.goto(path);
          await expect(page.locator("main h1")).toBeVisible();
          await expect(page.locator("main .animate-pulse")).toHaveCount(0);
          const found = await page.evaluate(() => {
            const shown = [...document.querySelectorAll<HTMLElement>("main *")].filter((e) => e.offsetParent);
            return {
              sideways: document.documentElement.scrollWidth - document.documentElement.clientWidth,
              // A table that scrolls inside its frame hides amounts.
              cut: shown
                .filter((e) => e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).overflowX !== "visible" && !e.matches(".truncate, .sr-only, input, select"))
                .map((e) => e.className),
              small: [...document.querySelectorAll<HTMLElement>("main button, main input:not(.sr-only), main select, main a")]
                .filter((e) => e.offsetParent && e.getBoundingClientRect().height < 43.5)
                .map((e) => e.textContent || e.id),
              sizes: [...new Set(shown.map((e) => getComputedStyle(e).fontSize))],
            };
          });
          expect(found.sideways, `${path} moves sideways`).toBeLessThanOrEqual(0);
          expect(found.cut, `${path} cuts something off`).toEqual([]);
          if (width === 360) expect(found.small, `${path} has small targets`).toEqual([]);
          expect(["12px", "14px", "16px", "20px"], path).toEqual(expect.arrayContaining(found.sizes));
        }
        expect(errors).toEqual([]);
      });
    }
  }
}

test("a deposit works with the keyboard only and ends in a slip", async ({ page, server }) => {
  await setCookies(page, { locale: "en" });
  server.answer = (name) => (name === "counter" ? { code: "ok", journalId: 1 } : undefined);
  await page.goto("/counter");
  await expect(page.getByLabel("Account number")).toBeFocused();
  await page.keyboard.type("1086548931");
  await expect(page.getByText("Raden Ayu Kusumaningtyas Wulandari", { exact: true })).toBeVisible();
  await page.keyboard.press("Tab");
  await page.keyboard.type("1500000");
  await page.keyboard.press("Enter");
  await expect(page.getByRole("button", { name: "Deposit Rp1.500.000" })).toBeFocused();
  expect(server.calls.some((call) => call.name === "counter")).toBe(false);
  await page.keyboard.press("Enter");
  await expect(page.getByText("Transaction complete")).toBeVisible();
  await expect(page.locator('article[data-balanced="true"]')).toBeVisible();
  await page.keyboard.press("Enter");
  await expect(page.getByLabel("Account number")).toHaveValue("");
  expect(server.calls.filter((call) => call.name === "counter")).toHaveLength(1);
});

test("a lost answer is looked up with the same key, and never sent again", async ({ page, server }) => {
  await setCookies(page, { locale: "en" });
  let known = false;
  server.answer = (name) => {
    if (name === "counter") return null;
    if (name === "settle_request") return known ? { code: "ok", journalId: 1 } : null;
  };
  await page.goto("/counter?account=1086548931");
  await page.getByLabel("Amount").fill("1500000");
  await page.getByLabel("Amount").press("Enter");
  await page.getByRole("button", { name: "Deposit Rp1.500.000" }).click();
  await expect(page.getByText("Status not known yet")).toBeVisible();

  // Closing the page does not lose track of it.
  await page.reload();
  await expect(page.getByText("Status not known yet")).toBeVisible();
  known = true;
  await expect(page.getByText("It went through and is recorded.")).toBeVisible();
  const sent = server.calls.filter((call) => call.name === "counter");
  const asked = server.calls.filter((call) => call.name === "settle_request");
  expect(sent).toHaveLength(1);
  expect(new Set(asked.map((call) => call.args.p_key))).toEqual(new Set([sent[0].args.p_key]));
});

test("a rejection needs a reason, and a refused approval says why", async ({ page, server }) => {
  server.person = person.supervisor;
  await setCookies(page, { locale: "en" });
  server.answer = (name) => (name === "decide_request" ? { code: "own_request" } : undefined);
  await page.goto("/approvals?id=1");
  await page.getByRole("button", { name: "Reject", exact: true }).click();
  await expect(page.getByRole("button", { name: "Reject Rp50.000.000" })).toBeDisabled();
  await page.getByLabel("Reason for rejection").fill("No documents");
  await page.getByRole("button", { name: "Reject Rp50.000.000" }).click();
  await expect(page.getByText("You cannot decide your own request.")).toBeVisible();
  expect(server.calls.find((call) => call.name === "decide_request")?.args).toMatchObject({
    p_id: 1,
    p_approve: false,
    p_reason: "No documents",
  });
});

test("a new request appears without refreshing", async ({ page, server }) => {
  server.person = person.supervisor;
  await setCookies(page, { locale: "en" });
  let items: object[] = [];
  server.answer = (name) => (name === "approvals" ? { code: "ok", items, next: null, canDecide: true, at: "2026-01-15T03:42:00Z" } : undefined);
  await page.goto("/approvals");
  await expect(page.getByText("No approvals are waiting")).toBeVisible();
  // Live updates are connected once the list was loaded a second time.
  await expect.poll(() => server.calls.filter((call) => call.name === "approvals").length).toBeGreaterThan(1);
  items = [request(1)];
  server.push({ requestId: 1, status: "pending" });
  await expect(page.getByText("Rp50.000.000")).toBeVisible({ timeout: 2_000 });
});

test("a page for another role explains itself and offers to switch", async ({ page, server }) => {
  await setCookies(page, { locale: "en" });
  await page.goto("/ledger");
  await expect(page.getByText("This page is not for your role")).toBeVisible();
  await page.getByRole("button", { name: "Switch to Finance" }).click();
  await expect(page.getByText("The books balance.")).toBeVisible();
  expect(server.person).toBe(person.finance);
});

test("a count that differs shows both sums before it goes to a supervisor", async ({ page }) => {
  await setCookies(page, { locale: "en" });
  await page.goto("/cash");
  await page.getByRole("button", { name: "Count and close" }).click();
  await page.getByLabel("Rp100.000", { exact: true }).fill("1");
  await page.getByRole("button", { name: "Check the count" }).click();
  await expect(page.getByText("Rp492.315.000")).toBeVisible();
  await expect(page.getByText("Short", { exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Ask to accept the difference" }).click();
  await expect(page.getByRole("button", { name: "Count and close" })).toBeVisible();
});

for (const width of [360, 768, 1440]) {
  for (const locale of ["id", "en", "zh"]) {
    test(`the side-by-side demo follows the story at ${width} px, ${locale}`, async ({ page, server }) => {
      await page.setViewportSize({ width, height: 900 });
      await setCookies(page, { locale, theme: locale === "en" ? "dark" : "light" });
      await page.route("http://localhost:5000/**", (route) =>
        route.fulfill({ contentType: "text/html", body: "<p>phone</p>" }),
      );
      await page.goto("/demo");
      const phone = page.locator("iframe").first();
      const staff = page.locator("iframe").last();
      await expect(phone).toHaveAttribute("src", /#\/join\/K7PM4X$/);
      expect(server.person).toBe(person.supervisor);
      await expect(phone).toBeVisible();
      await expect(page.getByText("SIMULASI").first()).toBeVisible();
      if (width === 360) {
        await expect(staff).toBeHidden();
        await page.locator("button[aria-pressed=false]").click();
        await expect(staff).toBeVisible();
        await expect(phone).toBeHidden();
      } else {
        await expect(staff).toBeVisible();
      }
      const step = page.locator('li[aria-current="step"]');
      await expect(step).toContainText("1");
      await page.waitForTimeout(500);
      server.push({ requestId: 1, status: "pending" });
      await expect(step).toContainText("2");
      server.push({ requestId: 1, status: "approved" });
      await expect(step).toContainText("3");
      const extra = await page.evaluate(() => [
        document.documentElement.scrollWidth - document.documentElement.clientWidth,
        document.documentElement.scrollHeight - document.documentElement.clientHeight,
      ]);
      expect(Math.max(...extra)).toBeLessThanOrEqual(0);
    });
  }
}

test("the demo says so when the customer app is not running", async ({ page }) => {
  await setCookies(page, { locale: "en" });
  await page.route("http://localhost:5000/**", (route) => route.abort());
  await page.goto("/demo");
  await expect(page.getByText("The customer app is not running")).toBeVisible();
  await expect(page.locator("iframe")).toBeVisible();
});
