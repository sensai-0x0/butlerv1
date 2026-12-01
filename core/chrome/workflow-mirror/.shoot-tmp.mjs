import { chromium } from 'playwright-core';
const dir = process.argv[2];
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 900, height: 420 }, deviceScaleFactor: 2 });
await page.goto(`file://${dir}/page.html`);
const cfg = (mode, n) => ({ type: 'cursor-config', visible: true, mode, stepCount: n });
await page.evaluate((c) => { view.update(c); view.move(420, 140); view.move(430, 150); }, cfg('listening', 0));
await page.waitForTimeout(900);
await page.screenshot({ path: `${dir}/listening.png`, clip: { x: 300, y: 60, width: 300, height: 180 } });
await page.evaluate((c) => {
  view.update(c);
  const pts = [[200, 150], [330, 150], [180, 230], [560, 380]];
  pts.forEach(([x, y], i) => { view.stitch(x, y); view.update({ ...c, stepCount: i + 1 }); });
  view.move(560, 380); view.move(565, 382);
}, cfg('building', 0));
await page.waitForTimeout(900);
await page.screenshot({ path: `${dir}/building.png` });
await browser.close();
