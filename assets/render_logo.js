// Renders the Xenon logo SVGs to PNG with Chromium.
// Usage: node assets/render_logo.js   (needs playwright: npm i -g playwright && npx playwright install chromium)
const fs = require("fs");
const path = require("path");
const { chromium } = require("playwright");

const dir = __dirname;
const jobs = [
	["xenon_logo.svg", "xenon_logo_512.png", 512],
	["xenon_logo.svg", "xenon_logo_256.png", 256],
	["xenon_icon.svg", "xenon_icon_32.png", 32],
];

(async () => {
	const browser = await chromium.launch();
	for (const [src, out, size] of jobs) {
		const page = await browser.newPage({ viewport: { width: size, height: size } });
		const svg = fs.readFileSync(path.join(dir, src)).toString("base64");
		await page.setContent(`<body style="margin:0"><img style="display:block" width="${size}" src="data:image/svg+xml;base64,${svg}">`);
		await page.locator("img").evaluate((img) => img.decode());
		await page.screenshot({ path: path.join(dir, out), omitBackground: true });
		console.log(`${out} (${size}px)`);
	}
	await browser.close();
})();
