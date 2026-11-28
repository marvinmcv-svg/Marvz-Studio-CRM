import { expect, test } from "@playwright/test";

test.describe("installable app (PWA)", () => {
  test("manifest is complete and its icons load", async ({ page, request }) => {
    const res = await request.get("/manifest.webmanifest");
    expect(res.ok()).toBeTruthy();
    const m = await res.json();
    expect(m.name).toContain("Squad CRM");
    expect(m.short_name).toBe("Squad CRM");
    expect(m.display).toBe("standalone");
    expect(m.start_url).toBe("/");
    const sizes = m.icons.map((i: { sizes: string }) => i.sizes);
    expect(sizes).toEqual(expect.arrayContaining(["192x192", "512x512"]));
    expect(m.icons.some((i: { purpose?: string }) => i.purpose === "maskable")).toBeTruthy();
    for (const icon of m.icons) {
      const r = await request.get(icon.src);
      expect(r.ok(), icon.src).toBeTruthy();
      expect(r.headers()["content-type"]).toContain("image/png");
    }
    await page.goto("/");
    await expect(page.locator('link[rel="manifest"]')).toHaveAttribute("href", "/manifest.webmanifest");
    await expect(page.locator('link[rel="apple-touch-icon"]')).toHaveAttribute("href", /apple-touch-icon\.png/);
    await expect(page.locator('meta[name="apple-mobile-web-app-capable"], meta[name="mobile-web-app-capable"]').first()).toHaveAttribute("content", "yes");
    const vp = await page.locator('meta[name="viewport"]').getAttribute("content");
    expect(vp).toContain("viewport-fit=cover");
  });

  test("PWA files are public (no sign-in redirect)", async ({ request }) => {
    for (const p of ["/manifest.webmanifest", "/sw.js", "/offline.html", "/icons/icon-192.png", "/icons/apple-touch-icon.png"]) {
      const r = await request.get(p, { maxRedirects: 0 });
      expect(r.status(), p).toBe(200);
    }
  });

  test("service worker installs, and offline shows the offline screen", async ({ page, context }, info) => {
    test.skip(info.project.name !== "desktop-light" && info.project.name !== "iphone-light", "runs once per form factor");
    await page.goto("/");
    // wait until the worker is fully activated (an async waitForFunction predicate would
    // return a Promise, which counts as truthy at once, and the reload would race the install)
    await page.evaluate(async () => {
      const reg = await navigator.serviceWorker.ready;
      const sw = reg.active!;
      if (sw.state !== "activated") await new Promise((r) => sw.addEventListener("statechange", () => sw.state === "activated" && r(null)));
    });
    await page.reload();
    await page.waitForFunction(() => !!navigator.serviceWorker.controller, null, { timeout: 10_000 });

    await context.setOffline(true);
    await page.goto("/pipeline").catch(() => { /* navigation is served by the service worker */ });
    await expect(page.getByRole("heading", { name: "You're offline" })).toBeVisible();
    await context.setOffline(false);
    await page.getByRole("button", { name: "Try again" }).click();
    await expect(page.locator("main h1")).toHaveText(/Pipeline/);
  });

  test("iOS launch screens: light and dark for every device, each image the right size", async ({ page, request }) => {
    await page.goto("/");
    const links = await page.locator('link[rel="apple-touch-startup-image"]').evaluateAll((els) =>
      els.map((e) => ({ href: e.getAttribute("href")!, media: e.getAttribute("media")! })));
    expect(links.length).toBeGreaterThanOrEqual(40);
    expect(links.filter((l) => l.media.includes("prefers-color-scheme: dark")).length).toBe(links.length / 2);
    // the current iPhone 16/17 Pro and iPad Pro M4 sizes are covered
    for (const m of ["(device-width: 402px) and (device-height: 874px)", "(device-width: 440px) and (device-height: 956px)", "(device-width: 1032px) and (device-height: 1376px)"]) {
      expect(links.some((l) => l.media.includes(m)), m).toBeTruthy();
    }
    for (const l of links) {
      const r = await request.get(l.href);
      expect(r.ok(), l.href).toBeTruthy();
      const buf = await r.body();
      const [w, h] = [buf.readUInt32BE(16), buf.readUInt32BE(20)]; // PNG IHDR
      const m = l.media.match(/device-width: (\d+)px\) and \(device-height: (\d+)px\) and \(-webkit-device-pixel-ratio: (\d)/)!;
      expect([w, h], l.href).toEqual([Number(m[1]) * Number(m[3]), Number(m[2]) * Number(m[3])]);
    }
  });

  test("manifest has store screenshots and opens in the existing window", async ({ request }) => {
    const m = await (await request.get("/manifest.webmanifest")).json();
    expect(m.launch_handler.client_mode).toContain("navigate-existing");
    expect(m.screenshots.map((s: { form_factor: string }) => s.form_factor)).toEqual(expect.arrayContaining(["wide", "narrow"]));
    for (const s of m.screenshots) {
      const buf = await (await request.get(s.src)).body();
      expect(`${buf.readUInt32BE(16)}x${buf.readUInt32BE(20)}`, s.src).toBe(s.sizes);
    }
  });
});

test.describe("install prompt", () => {
  test.use({ storageState: { cookies: [], origins: [] } });

  test("iPhone: offers the app, shows the Safari steps, and 'Not now' keeps it away", async ({ page }, info) => {
    test.skip(info.project.name !== "iphone-light", "iPhone Safari only");
    await page.goto("/");
    const card = page.getByRole("dialog", { name: "Install Squad CRM" });
    await expect(card).toBeVisible({ timeout: 6000 });
    await expect(card).toContainText("Get the Squad CRM app");
    await card.getByRole("button", { name: "Install" }).click();
    const steps = page.getByRole("dialog", { name: "Install Squad CRM" });
    await expect(steps).toContainText("Add to Home Screen");
    await steps.getByRole("button", { name: "Close" }).click();
    await expect(steps).toBeHidden();

    await page.reload();
    await page.waitForTimeout(3500);
    await expect(page.getByText("Get the Squad CRM app")).toBeHidden();
  });

  test("'Not now' hides the card", async ({ page }, info) => {
    test.skip(info.project.name !== "iphone-dark", "iPhone Safari only");
    await page.goto("/");
    await page.getByRole("button", { name: "Not now" }).click({ timeout: 6000 });
    await expect(page.getByText("Get the Squad CRM app")).toBeHidden();
    expect(await page.evaluate(() => localStorage.getItem("squad-install-dismissed"))).toBeTruthy();
  });

  test("desktop never shows the card", async ({ page }, info) => {
    test.skip(!info.project.name.startsWith("desktop"), "desktop only");
    await page.goto("/");
    await page.waitForTimeout(3500);
    await expect(page.getByText("Get the Squad CRM app")).toBeHidden();
  });
});
