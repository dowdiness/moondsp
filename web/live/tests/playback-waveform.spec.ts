import { expect, test } from '@playwright/test';
import { replaceCode } from './editor-helpers';

const attack = 'note("64 ~ 64 ~").attack(0.001).hold(0.005).release(0.002).pan(0.25)';
const sustained = 'note("60 64 67 65").fast(3).pan(tri).room(0.6).delay(0.4).release(1)';
const fan = `bpm(1000);let a=note("60").pan(tri).release(2);stack(${Array(73).fill('a').join(',')})`;

for (const rate of [44100, 48000]) {
  for (const delay of [0, 120]) {
    test(`live attack matches local PCM at ${rate} Hz with ${delay} ms receipt delay`, async ({ page }) => {
      await page.goto(`/?sampleRate=${rate}`);
      await replaceCode(page, attack);
      const check = await page.evaluateHandle(async ms => (await import('/arena/waveform.js')).watchLive(ms), delay);
      await page.locator('#start').click();
      await expect(page.locator('#status').getByText('Playing', { exact: true })).toBeVisible();
      await page.waitForFunction(() => window.__moondspEngine!.onsetStatistics()!.written >= 2);
      await check.evaluate((verify, args) => verify(args.rate, args.attack), { rate, attack });
    });
  }
  for (const [name, text] of Object.entries({ attack, sustained, fan })) {
    test(`output tap preserves ${name} at ${rate} Hz`, async ({ page }) => {
      test.skip(!await page.evaluate(() => 'suspend' in OfflineAudioContext.prototype),
        'Fixed-frame publication requires OfflineAudioContext.suspend');
      const render = async (tap: boolean) => {
        await page.goto('/');
        return page.evaluate(async args => {
          const { offline } = await import('/arena/waveform.js');
          return offline(args.rate, args.text, args.blocks, args.tap);
        }, { rate, text, blocks: name === 'fan' ? 72 : 512, tap });
      };
      const original = await render(false);
      expect(await render(true)).toEqual(original);
    });
  }
}
