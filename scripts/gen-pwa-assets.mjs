#!/usr/bin/env node
/**
 * Generates the iOS launch screens (apple-touch-startup-image) in light and dark
 * for every current iPhone and iPad portrait size, plus the manifest screenshots.
 *
 *   node scripts/gen-pwa-assets.mjs            # splash screens only
 *   node scripts/gen-pwa-assets.mjs --shots    # also screenshots (needs the app on :3000)
 *
 * Output: public/splash/*.png, public/screenshots/*.png, src/lib/splash.json
 */
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { chromium } from "playwright";

// CSS width x height (portrait) and device pixel ratio
export const DEVICES = [
  // iPhones
  [440, 956, 3], // 16 Pro Max / 17 Pro Max
  [402, 874, 3], // 16 Pro / 17 / 17 Pro
  [430, 932, 3], // 14 Pro Max, 15/16 Plus, 15 Pro Max
  [393, 852, 3], // 14 Pro, 15, 15 Pro, 16
  [428, 926, 3], // 12/13 Pro Max, 14 Plus
  [390, 844, 3], // 12, 13, 14, 16e
  [375, 812, 3], // X, XS, 11 Pro, 12/13 mini
  [414, 896, 3], // XS Max, 11 Pro Max
  [414, 896, 2], // XR, 11
  [414, 736, 3], // 6–8 Plus
  [375, 667, 2], // SE 2/3, 6–8
  [320, 568, 2], // SE 1st gen
  // iPads
  [1032, 1376, 2], // iPad Pro 13" M4
  [1024, 1366, 2], // iPad Pro 12.9"
  [834, 1210, 2], // iPad Pro 11" M4
  [834, 1194, 2], // iPad Pro 11"
  [820, 1180, 2], // iPad Air 10.9", iPad 10th
  [834, 1112, 2], // iPad Air 10.5"
  [810, 1080, 2], // iPad 10.2"
  [768, 1024, 2], // iPad mini 5, iPad 9.7"
  [744, 1133, 2], // iPad mini 6/7
];

const THEMES = {
  light: { bg: "#fafafa", ink: "#09090b", sub: "#71717a" },
  dark: { bg: "#08080a", ink: "#ededef", sub: "#71717a" },
};

const icon = readFileSync("public/icons/icon.svg", "utf8");
const iconUri = `data:image/svg+xml;base64,${Buffer.from(icon).toString("base64")}`;

const page = (t, w) => `<!doctype html><html><head><style>
  html,body{margin:0;height:100%;background:${t.bg}}
  body{display:flex;flex-direction:column;align-items:center;justify-content:center;
    font-family:-apple-system,"SF Pro Display",system-ui,sans-serif;-webkit-font-smoothing:antialiased}
  img{width:${Math.round(Math.min(w * 0.24, 120))}px;height:auto;border-radius:22.5%;
}
  h1{margin:22px 0 0;font-size:${w > 700 ? 26 : 21}px;font-weight:600;letter-spacing:-.02em;color:${t.ink}}
  p{margin:4px 0 0;font-size:${w > 700 ? 15 : 13}px;color:${t.sub}}
</style></head><body><img src="${iconUri}" alt=""><h1>Squad CRM</h1><p>Marvz Studio</p></body></html>`;

const browser = await chromium.launch();
mkdirSync("public/splash", { recursive: true });
const manifest = [];
for (const [w, h, dpr] of DEVICES) {
  for (const [name, t] of Object.entries(THEMES)) {
    const ctx = await browser.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: dpr });
    const p = await ctx.newPage();
    await p.setContent(page(t, w));
    const file = `/splash/${name}-${w * dpr}x${h * dpr}.png`;
    await p.screenshot({ path: `public${file}` });
    await ctx.close();
    manifest.push({
      url: file,
      media: `(device-width: ${w}px) and (device-height: ${h}px) and (-webkit-device-pixel-ratio: ${dpr}) and (orientation: portrait) and (prefers-color-scheme: ${name})`,
    });
  }
}
writeFileSync("src/lib/splash.json", JSON.stringify(manifest, null, 1) + "\n");
console.log(`${manifest.length} launch screens`);

if (process.argv.includes("--shots")) {
  mkdirSync("public/screenshots", { recursive: true });
  const shots = [
    { file: "wide-overview", path: "/", vp: { width: 1280, height: 800 }, dpr: 1 },
    { file: "wide-pipeline", path: "/pipeline", vp: { width: 1280, height: 800 }, dpr: 1 },
    { file: "narrow-overview", path: "/", vp: { width: 390, height: 844 }, dpr: 2 },
    { file: "narrow-pipeline", path: "/pipeline", vp: { width: 390, height: 844 }, dpr: 2 },
  ];
  for (const s of shots) {
    const ctx = await browser.newContext({ viewport: s.vp, deviceScaleFactor: s.dpr, colorScheme: "dark" });
    const p = await ctx.newPage();
    await p.goto(`http://localhost:3000${s.path}`, { waitUntil: "networkidle" });
    // hide the demo banner and dev overlays so the shots look like the real app
    await p.addStyleTag({ content: "[data-demo-banner],nextjs-portal{display:none!important}" });
    await p.waitForTimeout(300);
    await p.screenshot({ path: `public/screenshots/${s.file}.png` });
    await ctx.close();
  }
  console.log(`${shots.length} screenshots`);
}
await browser.close();
