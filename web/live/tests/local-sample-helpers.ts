import { expect, type Page } from "@playwright/test";

// For stereo fixtures only the left channel carries the tone.
export function tone(hz: number, frames = 48000, channels: 1 | 2 = 1) {
  const stride = 2 * channels;
  const buffer = Buffer.alloc(44 + stride * frames);
  buffer.write("RIFF");
  buffer.writeUInt32LE(buffer.length - 8, 4);
  buffer.write("WAVEfmt ", 8);
  buffer.writeUInt32LE(16, 16);
  buffer.writeUInt16LE(1, 20);
  buffer.writeUInt16LE(channels, 22);
  buffer.writeUInt32LE(48000, 24);
  buffer.writeUInt32LE(48000 * stride, 28);
  buffer.writeUInt16LE(stride, 32);
  buffer.writeUInt16LE(16, 34);
  buffer.write("data", 36);
  buffer.writeUInt32LE(stride * frames, 40);
  for (let i = 0; i < frames; i++) buffer.writeInt16LE(18000 * Math.sin(2 * Math.PI * hz * i / 48000), 44 + stride * i);
  return { name: "voice.wav", mimeType: "audio/wav", buffer };
}

export async function frequency(page: Page) {
  return page.evaluate(() => {
    const samples = new Float32Array(1024);
    const rate = window.__moondspEngine!.readWaveform(samples);
    if (!rate || Math.max(...samples) < 0.005) return 0;
    const rises = [];
    for (let i = 1; i < samples.length; i++) if (samples[i - 1] < 0 && samples[i] >= 0) rises.push(i);
    return rate * (rises.length - 1) / (rises.at(-1)! - rises[0]);
  });
}

export async function expectFrequency(page: Page, hz: number) {
  // Playwright backs off to 1 s, which can repeatedly miss a 0.5 s transposed note.
  await expect.poll(async () => Math.abs(await frequency(page) - hz), {
    intervals: [100],
    message: `Expected playback within 2 Hz of ${hz} Hz`,
  }).toBeLessThan(2);
}
