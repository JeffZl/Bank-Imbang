// Draws the app icons from the brand mark. Run again only if the mark or primary color changes.
import { writeFileSync } from "node:fs";
import { chromium } from "@playwright/test";
import { tokens } from "./tokens.mjs";

const { primary, onPrimary } = tokens.color.light;
const res = "apps/mobile/android/app/src/main/res";
const appIcon = "apps/mobile/ios/Runner/Assets.xcassets/AppIcon.appiconset";
const icons = [
  ["apps/mobile/web/favicon.png", 32, 1, 5],
  ["apps/mobile/web/icons/Icon-192.png", 192, 1, 5],
  ["apps/mobile/web/icons/Icon-512.png", 512, 1, 5],
  // Maskable icons are cropped by the device, so the mark stays in the middle.
  ["apps/mobile/web/icons/Icon-maskable-192.png", 192, 0.75, 0],
  ["apps/mobile/web/icons/Icon-maskable-512.png", 512, 0.75, 0],
  [`${res}/mipmap-mdpi/ic_launcher.png`, 48, 1, 5],
  [`${res}/mipmap-hdpi/ic_launcher.png`, 72, 1, 5],
  [`${res}/mipmap-xhdpi/ic_launcher.png`, 96, 1, 5],
  [`${res}/mipmap-xxhdpi/ic_launcher.png`, 144, 1, 5],
  [`${res}/mipmap-xxxhdpi/ic_launcher.png`, 192, 1, 5],
  // An iPhone rounds the corners itself and allows no transparency.
  ...[[20, 1, 2, 3], [29, 1, 2, 3], [40, 1, 2, 3], [60, 2, 3], [76, 1, 2], [83.5, 2], [1024, 1]].flatMap(([size, ...scales]) =>
    scales.map((scale) => [`${appIcon}/Icon-App-${size}x${size}@${scale}x.png`, size * scale, 0.85, 0])),
];

const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage();
for (const [path, size, scale, corner] of icons) {
  await page.setViewportSize({ width: size, height: size });
  await page.setContent(`<style>body{margin:0}svg{display:block}</style>
    <svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 24 24">
      <rect width="24" height="24" rx="${corner}" fill="${primary}"/>
      <g fill="${onPrimary}" transform="translate(12 12) scale(${scale}) translate(-12 -12)">
        <path d="M11 4h2v16h-2zM4 9h5v6H4zM15 9h5v6h-5z"/>
      </g>
    </svg>`);
  writeFileSync(path, await page.screenshot({ omitBackground: corner > 0 }));
}
await browser.close();
console.log(`wrote ${icons.length} icons`);
