import type { Page } from "@playwright/test";
import { application, dayClosing, loanDetail, proof, request } from "./bank-data";
import { expect, test } from "./fixtures";

const setCookies = (page: Page, cookies: Record<string, string>) =>
  page.context().addCookies(
    Object.entries(cookies).map(([name, value]) => ({ name, value, url: "http://localhost:3100" })),
  );

const person = { service: 1, teller: 2, supervisor: 3, fraud: 4, loans: 5, finance: 6, operations: 7, auditor: 8 };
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
  [person.supervisor, "/approvals?id=5"],
  [person.supervisor, "/approvals?id=6"],
  [person.fraud, "/tasks"],
  [person.fraud, "/fraud"],
  [person.fraud, "/fraud?id=1"],
  [person.fraud, "/fraud?view=done&id=8"],
  [person.fraud, "/fraud?view=frozen"],
  [person.fraud, "/customers/1"],
  [person.loans, "/tasks"],
  [person.loans, "/loans"],
  [person.loans, "/loans?id=1"],
  [person.loans, "/loans?view=decided&id=4"],
  [person.loans, "/loans?view=running"],
  [person.loans, "/loans?view=overdue&id=1"],
  [person.loans, "/loans?view=ended"],
  [person.loans, "/customers/1"],
  [person.supervisor, "/approvals?id=11"],
  [person.supervisor, "/approvals?id=12"],
  [person.finance, "/tasks"],
  [person.finance, "/ledger"],
  [person.finance, "/ledger/journals"],
  [person.finance, "/ledger/reports"],
  [person.finance, "/ledger/accounts/1020"],
  [person.finance, "/journals/1"],
  [person.operations, "/tasks"],
  [person.operations, "/clearing"],
  [person.operations, "/clearing?view=incoming"],
  [person.supervisor, "/clearing?view=closed"],
  [person.operations, "/operations"],
  [person.auditor, "/operations"],
  [person.supervisor, "/approvals?id=7"],
  // Not for this role: it says so and offers to switch.
  [person.operations, "/counter"],
  [person.operations, "/proof"],
  [person.auditor, "/audit"],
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
          if (path === "/proof") {
            await page.locator("section").last().getByRole("button").click();
            await expect(page.locator("section").last().getByRole("listitem")).toHaveCount(10);
          }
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

test("a fraud case is decided with a note, and only by the officer", async ({ page, server }) => {
  server.person = person.fraud;
  await setCookies(page, { locale: "en" });
  server.answer = (name) => (name === "decide_case" ? { code: "ok", status: "cleared" } : undefined);
  await page.goto("/fraud?id=1");
  await expect(page.getByText("From Rp10.000.000, to someone never paid before, between 23:00 and 05:00.")).toBeVisible();
  await page.getByRole("button", { name: "Nothing wrong" }).click();
  const close = page.getByRole("button", { name: "Close the case as safe" });
  await expect(close).toBeDisabled();
  await page.getByLabel("Note").fill("Called the customer");
  await close.click();
  await expect.poll(() => server.calls.find((call) => call.name === "decide_case")?.args).toEqual({
    p_id: 1, p_action: "clear", p_note: "Called the customer",
  });
  server.person = person.auditor;
  await page.goto("/fraud?id=1");
  await expect(page.getByText("Waiting for a fraud officer's decision.")).toBeVisible();
  await expect(page.getByRole("button", { name: "Freeze account" })).toHaveCount(0);
});

test("a thousand transfers are sent once each, also when answers are lost", async ({ page, server }) => {
  server.person = person.auditor;
  await setCookies(page, { locale: "en" });
  const asked = new Map<number, number>();
  let finished = false;
  server.answer = (name, args) => {
    if (name === "start_proof") return { code: "ok", run: 7, size: 1000 };
    if (name === "proof") return { code: "ok", ...proof, load: null, tap: null };
    if (name === "finish_proof") {
      finished = true;
      return { code: "ok", result: proof.load! };
    }
    if (name !== "proof_transfer") return undefined;
    const number = args.p_number as number;
    asked.set(number, (asked.get(number) ?? 0) + 1);
    // Every hundredth answer is lost the first time.
    if (number % 100 === 0 && asked.get(number) === 1) return null;
    return { code: number % 10 === 0 ? "insufficient_funds" : "ok" };
  };
  await page.goto("/proof");
  await page.getByRole("button", { name: "Send 1.000 transfers at once" }).click();
  await expect(page.getByText("Not one rupiah was lost or created.")).toBeVisible({ timeout: 30_000 });
  expect(finished).toBe(true);
  expect([...asked.keys()].sort((a, b) => a - b)).toEqual(Array.from({ length: 1000 }, (_, i) => i + 1));
  expect([...asked.values()].filter((times) => times === 2)).toHaveLength(10);
});

test("five taps send the same request and show the same journal", async ({ page, server }) => {
  server.person = person.operations;
  await setCookies(page, { locale: "en" });
  server.answer = (name) =>
    name === "start_proof" ? { code: "ok", run: 7, size: 1 }
    : name === "proof_transfer" ? { code: "ok", reference: "TRF-1" }
    : name === "finish_proof" ? { code: "ok", result: proof.tap! } : undefined;
  await page.goto("/proof");
  await page.getByRole("button", { name: "Tap 5 times" }).click();
  await expect(page.getByText("TRF-1")).toHaveCount(5);
  await expect(page.getByText("1 journal was created")).toBeVisible();
  const sent = server.calls.filter((call) => call.name === "proof_transfer").map((call) => call.args);
  expect(sent).toEqual(Array(5).fill({ p_run: 7, p_number: 1 }));
});

test("the proof page says when the next test can run", async ({ page, server }) => {
  server.person = person.finance;
  await setCookies(page, { locale: "en" });
  server.answer = (name) => (name === "start_proof" ? { code: "proof_busy", retryAt: new Date(Date.now() + 60_000).toISOString() } : undefined);
  await page.goto("/proof");
  const start = page.getByRole("button", { name: "Send 1.000 transfers at once" });
  await start.click();
  await expect(page.getByText("Another test is running on the same server.")).toBeVisible();
  await expect(page.getByText("Can run again at")).toBeVisible();
  await expect(start).toBeDisabled();
});

test("customer service resets a PIN and asks to close an account", async ({ page, server }) => {
  server.person = person.service;
  await setCookies(page, { locale: "en" });
  server.answer = (name) =>
    name === "reset_pin" ? { code: "ok" } : name === "request_closing" ? { code: "last_account" } : undefined;
  await page.goto("/customers/1");
  await page.getByRole("button", { name: "Reset PIN" }).click();
  await page.getByRole("button", { name: "Reset to 123456" }).click();
  await expect(page.getByText("The PIN is 123456 again.")).toBeVisible();
  await page.getByRole("button", { name: "Close account" }).click();
  await page.getByLabel("Reason for closing").fill("Moving abroad");
  await page.getByRole("button", { name: "Send to supervisor" }).click();
  await expect(page.getByText("The customer has no other active account")).toBeVisible();
  // Nobody but fraud, supervisors, and auditors hears about a case.
  await expect(page.getByText("A fraud case is waiting")).toHaveCount(0);
});

test("operations sends the batch, asks about silence, and receives money once", async ({ page, server }) => {
  server.person = person.operations;
  await setCookies(page, { locale: "en" });
  let lost = true;
  server.answer = (name) => {
    if (name === "send_batch" || name === "ask_bank" || name === "settle_request") return { code: "ok" };
    // The first answer is lost. The page asks what happened instead of sending again.
    if (name === "simulate_incoming") return lost ? ((lost = false), null) : { code: "ok" };
  };
  await page.goto("/clearing");
  await expect(page.getByText("Every rupiah in clearing belongs to a transfer.")).toBeVisible();
  await page.getByRole("button", { name: "Send batch of Rp2.500.000.000" }).click();
  await expect.poll(() => server.calls.filter((call) => call.name === "send_batch")).toHaveLength(1);
  await page.getByRole("button", { name: "Ask again" }).click();
  await expect.poll(() => server.calls.find((call) => call.name === "ask_bank")?.args).toEqual({ p_transfer: 1 });
  await page.getByRole("link", { name: "Incoming" }).click();
  await page.getByLabel("Receiving account number").fill("1086548931");
  await page.getByRole("button", { name: "Receive the transfer" }).click();
  await expect(page.getByText("The incoming transfer is posted.")).toBeVisible();
  expect(server.calls.filter((call) => call.name === "simulate_incoming")).toHaveLength(1);
  // Others may look, but not act.
  server.person = person.auditor;
  await page.goto("/clearing");
  await expect(page.getByText("Only operations sends batches")).toBeVisible();
  await expect(page.getByRole("button", { name: /Send batch|Ask again/ })).toHaveCount(0);
});

test("operations runs what is due, and hears how it went", async ({ page, server }) => {
  server.person = person.operations;
  await setCookies(page, { locale: "en" });
  server.answer = (name) => (name === "run_schedules" ? { code: "ok", done: 1, failed: 1, left: 0 } : undefined);
  await page.goto("/tasks");
  await expect(page.getByText("3 scheduled transfers today")).toBeVisible();
  await page.getByRole("link", { name: "Open operations" }).click();
  await page.getByRole("button", { name: "Run 2 transfers" }).click();
  await expect(page.getByText("1 sent, 1 not sent.")).toBeVisible();
  expect(server.calls.filter((call) => call.name === "run_schedules")).toHaveLength(1);
  // Why the last one failed is in words, not a code.
  await expect(page.getByText("Not enough balance. No money has moved.")).toBeVisible();
  server.person = person.auditor;
  await page.goto("/operations");
  await expect(page.getByText("Only operations runs scheduled transfers.")).toBeVisible();
  await expect(page.getByRole("button", { name: /^Run/ })).toHaveCount(0);
});

test("customer service unblocks a card it blocked, with a reason", async ({ page, server }) => {
  server.person = person.service;
  await setCookies(page, { locale: "en" });
  server.answer = (name) => (name === "block_customer_card" ? { code: "ok" } : undefined);
  await page.goto("/customers/1");
  await expect(page.getByText("Ends in 5356")).toBeVisible();
  await page.getByRole("button", { name: "Unblock card" }).click();
  await page.getByLabel("Reason for unblocking").fill("Card found again");
  await page.getByRole("button", { name: "Unblock card" }).click();
  await expect.poll(() => server.calls.find((call) => call.name === "block_customer_card")?.args)
    .toEqual({ p_customer: 1, p_blocked: false, p_reason: "Card found again" });
  server.person = person.teller;
  await page.goto("/customers/1");
  await expect(page.getByText("Ends in 5356")).toBeVisible();
  await expect(page.getByRole("button", { name: "Unblock card" })).toHaveCount(0);
});

test("the audit log can be narrowed down", async ({ page, server }) => {
  server.person = person.auditor;
  await setCookies(page, { locale: "en" });
  await page.goto("/audit");
  await expect(page.getByText("Active to Frozen")).toBeVisible();
  await page.getByLabel("Type").selectOption({ label: "Who viewed a customer" });
  await page.getByLabel("Staff member").selectOption({ index: 1 });
  await expect.poll(() => server.calls.filter((call) => call.name === "audit_log").at(-1)?.args).toMatchObject({ p_kind: "view", p_staff: 1 });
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

test("closing a day goes on step by step, survives a lost answer, and says when it is done", async ({ page, server }) => {
  server.person = person.operations;
  await setCookies(page, { locale: "en" });
  const open = dayClosing({ date: "2026-01-15", status: "open", run: null, months: [], tellers: ["Bayu Adiputra"], waiting: 2 });
  let now = open;
  let calls = 0;
  const running = (steps: object) => dayClosing({ date: "2026-01-15", months: [], run: { ...dayClosing().run!, date: "2026-01-15", until: "2026-01-15", status: "running", steps } });
  server.answer = (name) => {
    if (name === "close_day") return { code: "ok", ...(now = running({})) };
    if (name === "continue_closing") {
      calls++;
      if (calls === 2) return null;
      now = calls < 4
        ? running({ requests: { status: "done", result: { expired: calls } } })
        : { ...running({}), date: "2026-01-16", status: "open", run: { ...running({}).run!, status: "done", steps: { next_day: { status: "done", result: { date: "2026-01-16" } } } } };
      return { code: "ok", ...now };
    }
    return name === "day_closing" ? { code: "ok", ...now } : undefined;
  };
  await page.goto("/operations");
  // With a drawer open there is nothing to press, and it says whose it is.
  await expect(page.getByText("A cash drawer is still open: Bayu Adiputra.")).toBeVisible();
  await expect(page.getByRole("button", { name: "Close Jan 15, 2026" })).toBeDisabled();
  await expect(page.getByText("2 undecided requests will expire.")).toBeVisible();
  now = { ...open, tellers: [] };
  await page.reload();
  await expect(page.getByRole("button", { name: "Close up to Jan 31, 2026" })).toBeEnabled();
  await page.getByRole("button", { name: "Close Jan 15, 2026" }).click();
  await expect(page.getByText("No answer. Trying again, and no step is done twice.")).toBeVisible();
  await expect(page.getByText("Jan 15, 2026 is closed")).toBeVisible({ timeout: 10_000 });
  await expect(page.getByRole("button", { name: "Close Jan 16, 2026" })).toBeEnabled();
  expect(server.calls.filter((call) => call.name === "close_day").map((call) => call.args)).toEqual([{ p_to_month_end: false }]);
  expect(calls).toBe(4);
});

test("a closing that failed says why, and only operations can go on", async ({ page, server }) => {
  server.person = person.operations;
  await setCookies(page, { locale: "en" });
  server.answer = (name) => (name === "continue_closing" ? { code: "ok", ...dayClosing() } : undefined);
  await page.goto("/operations");
  await expect(page.getByText("The books do not agree. The date does not change until this is fixed.")).toBeVisible();
  await expect(page.getByText("Balances equal their transactions")).toBeVisible();
  await page.getByRole("button", { name: "Try this step again" }).click();
  await expect.poll(() => server.calls.filter((call) => call.name === "continue_closing").length).toBe(1);
  await expect(page.getByRole("button", { name: "Try this step again" })).toBeEnabled();
  server.person = person.auditor;
  await page.goto("/operations");
  await expect(page.getByText("Only operations closes the day.")).toBeVisible();
  await expect(page.getByRole("button", { name: "Try this step again" })).toHaveCount(0);
});

test("a time deposit shows its term, and only the fraud officer can act on it", async ({ page, server }) => {
  await setCookies(page, { locale: "id" });
  const row = page.locator("main li").filter({ hasText: "12 bulan, 3,25% per tahun" });
  for (const [id, buttons] of [[person.service, []], [person.teller, []], [person.fraud, ["Bekukan rekening"]]] as const) {
    server.person = id;
    await page.goto("/customers/1");
    await expect(row.getByText("Jatuh tempo 31 Des 2026")).toBeVisible();
    await expect(row.getByText("Perpanjang, bunga ke rekening")).toBeVisible();
    await expect(row.getByRole("button")).toHaveText([...buttons]);
    await expect(row.getByRole("link")).toHaveCount(0);
  }
});

test("the reports show both sides, and a phone shows one period at a time", async ({ page, server }) => {
  server.person = person.finance;
  await setCookies(page, { locale: "en" });
  await page.setViewportSize({ width: 1440, height: 900 });
  await page.goto("/ledger");
  await page.getByRole("link", { name: "Financial reports" }).click();
  await expect(page.getByRole("heading", { name: "Balance sheet as of Jan 14, 2026" })).toBeVisible();
  await expect(page.getByText("In balance. Assets equal liabilities plus equity.")).toBeVisible();
  await expect(page.getByText("1.145.879.315.000")).toHaveCount(2);
  // Accounts without money are left out of the balance sheet.
  await expect(page.getByRole("link", { name: "Loans" })).toHaveCount(0);
  await expect(page.getByRole("columnheader")).toHaveText(["Account", "That day", "Month to date", "Year to date"]);
  await page.getByLabel("Closed day").fill("2025-12-31");
  await expect.poll(() => server.calls.filter((call) => call.name === "financial_reports").at(-1)?.args).toEqual({ p_date: "2025-12-31" });
  await page.setViewportSize({ width: 360, height: 800 });
  const profit = page.getByRole("row", { name: /Profit \(loss\)/ });
  await expect(profit.getByRole("cell")).toHaveText(["Profit (loss)", "-3.446.584"]);
  await page.getByLabel("Period").selectOption("That day");
  await expect(profit.getByRole("cell")).toHaveText(["Profit (loss)", "-18.020"]);
});

test("an application goes to a supervisor with a note, or is rejected with a reason", async ({ page, server }) => {
  server.person = person.loans;
  await setCookies(page, { locale: "en" });
  let status: "review" | "waiting" = "review";
  server.answer = (name) => {
    if (name === "review_application") {
      status = "waiting";
      return { code: "ok", requestId: 11 };
    }
    if (name === "loan_application" && status === "waiting") {
      return { code: "ok", ...application(1, { status }), canReview: false, requestId: 11, accounts: [], loans: [] };
    }
  };
  await page.goto("/tasks");
  await expect(page.getByRole("heading", { name: "2 applications to review" })).toBeVisible();
  await page.locator('main a[href="/loans?id=1"]').click();
  await expect(page.getByText("31.8%, at most 35%")).toBeVisible();
  await expect(page.getByText("Came back from approval. Not enough balance.")).toBeVisible();
  // A rejection needs a reason.
  await page.getByRole("button", { name: "Reject", exact: true }).click();
  await expect(page.getByRole("button", { name: "Reject the application" })).toBeDisabled();
  await page.getByRole("button", { name: "Back", exact: true }).click();
  await page.getByLabel("Note for the supervisor").fill("Checked");
  await page.getByRole("button", { name: "Send to a supervisor" }).click();
  await expect(page.getByRole("link", { name: "See the approval request" })).toHaveAttribute("href", "/approvals?id=11");
  expect(server.calls.filter((call) => call.name === "review_application").map((call) => call.args)).toEqual([{ p_id: 1, p_send: true, p_note: "Checked" }]);
});

test("installments above the limit can only be rejected", async ({ page, server }) => {
  server.person = person.loans;
  await setCookies(page, { locale: "en" });
  const base = application(1);
  server.answer = (name) =>
    name === "loan_application"
      ? { code: "ok", ...base, quote: { ...base.quote, ratio: 35.6, fits: false }, canReview: true, requestId: null, accounts: [], loans: [] }
      : undefined;
  await page.goto("/loans?id=1");
  await expect(page.getByText("35.6%, at most 35%")).toBeVisible();
  await expect(page.getByText("All installments together are above the allowed share of income.")).toBeVisible();
  await expect(page.getByRole("button", { name: "Send to a supervisor" })).toBeDisabled();
  await expect(page.getByRole("button", { name: "Reject", exact: true })).toBeEnabled();
});

test("only the loan officer asks to write a loan off, and the supervisor sees why", async ({ page, server }) => {
  server.person = person.supervisor;
  await setCookies(page, { locale: "en" });
  await page.goto("/loans?view=overdue&id=1");
  await expect(page.getByRole("row", { name: /Over 90 days/ })).toBeVisible();
  await expect(page.getByText("More than 90 days late, so new interest is no longer counted as income.")).toBeVisible();
  await expect(page.getByRole("button", { name: "Write off" })).toHaveCount(0);

  let asked = false;
  server.person = person.loans;
  server.answer = (name) => {
    if (name === "request_write_off") {
      asked = true;
      return { code: "ok", requestId: 12 };
    }
    if (name === "loan" && asked) return { code: "ok", ...loanDetail(1, { request: request(12) }) };
  };
  await page.goto("/loans?view=overdue&id=1");
  await page.getByRole("button", { name: "Write off" }).click();
  await page.getByLabel("Reason for writing it off").fill("No answer since October");
  await page.getByRole("button", { name: "Request the write-off" }).click();
  await expect(page.getByRole("link", { name: "See the approval request" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Write off" })).toHaveCount(0);

  server.person = person.supervisor;
  await page.goto("/approvals?id=11");
  await expect(page.getByText("Penghasilan sudah diperiksa lewat telepon")).toBeVisible();
  await expect(page.getByText("31.8%, at most 35%")).toBeVisible();
  await expect(page.getByRole("button", { name: "Approve Rp200.000.000" })).toBeVisible();
  await page.goto("/approvals?id=12");
  await expect(page.getByText("The bank books this as a loss. The customer still owes it.")).toBeVisible();
});

test("a teller sees a customer's loans but cannot open them", async ({ page, server }) => {
  await setCookies(page, { locale: "en" });
  await page.goto("/customers/1");
  await expect(page.getByText("95 days late")).toBeVisible();
  await expect(page.locator('main a[href^="/loans"]')).toHaveCount(0);
  server.person = person.loans;
  await page.goto("/customers/1");
  await expect(page.locator('main a[href="/loans?view=running&id=1"]')).toBeVisible();
});
