const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({ channel: 'msedge', headless: true });
  try {
    for (const width of [390, 1440]) {
      const page = await browser.newPage({ viewport: { width, height: 850 } });
      await page.goto(pathToFileURL(path.resolve('review/index.html')).href);
      const current = page.locator('.guide a[aria-current="location"]');
      const marker = locator => locator.evaluate(el => {
        const s = getComputedStyle(el, '::after');
        return [s.borderTopStyle, s.borderTopWidth, s.width, s.height];
      });
      assert.deepEqual(await marker(current), ['solid','1px','8px','8px']);
      // Compare normal rendering in the same browser with the original stylesheet.
      await page.evaluate(() => document.fonts.ready);
      const screenshot = () => page.screenshot({ animations: 'disabled' });
      const proposed = await screenshot();
      const original = execFileSync('git',['show','HEAD:review/style.css'],{ encoding:'utf8' });
      await page.evaluate(css => {
        const link = document.querySelector('link[rel="stylesheet"]');
        const style = document.createElement('style');
        style.textContent = css;
        style.id = 'lab-baseline';
        link.after(style);
        link.disabled = true;
      },original);
      assert.ok(proposed.equals(await screenshot()),'Unexpected normal-mode pixel change');
      await page.evaluate(() => {
        document.querySelector('link[rel="stylesheet"]').disabled = false;
        document.getElementById('lab-baseline').remove();
      });
      await page.emulateMedia({ forcedColors: 'active' });
      assert.deepEqual(await marker(current), ['double','3px','10px','10px']);
      assert.deepEqual(await marker(page.locator('.guide a:not([aria-current])').first()),
        ['solid','1px','8px','8px']);
      const first = await current.getAttribute('href');
      await page.evaluate(() => window.scrollTo(0, document.body.scrollHeight));
      await page.waitForFunction(old => document.querySelector('.guide a[aria-current]').hash !== old, first);
      assert.deepEqual(await marker(current), ['double','3px','10px','10px']);
      await page.close();
    }
  } finally { await browser.close(); }
})().catch(err => { console.error(err); process.exitCode = 1; });
