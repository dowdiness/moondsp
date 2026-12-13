// The built-in sample bank's recordings (ADR-0026), served as 48 kHz
// FLAC files under /samples/vcsl/ (see SOURCE.md there), which
// `decodeAudioData` decodes and resamples to the context's rate. Which samples
// are recorded vs generated is defined once in MoonBit (`@score.Sample::source`).

/** Fetches and decodes one recorded sample into an `AudioBuffer` in `ctx`. */
export async function decodeRecordedSample(ctx, name, signal) {
  const url = `/samples/vcsl/${name}.flac`;
  const response = await fetch(url, { signal });
  if (!response.ok) throw new Error(`fetch ${url}: ${response.status}`);
  return ctx.decodeAudioData(await response.arrayBuffer());
}

/** One recording, fetched and decoded in `ctx`, as a `sample-load` message. */
async function recording(ctx, { name, slot, channels }, signal) {
  const decoded = await decodeRecordedSample(ctx, name, signal);
  if (decoded.numberOfChannels !== channels) throw new Error(`Expected ${channels} channels for ${name}, decoded ${decoded.numberOfChannels}`);
  const data = new Float32Array(decoded.length * channels);
  if (channels === 1) {
    decoded.copyFromChannel(data, 0);
  } else {
    const left = decoded.getChannelData(0);
    const right = decoded.getChannelData(1);
    for (let i = 0; i < decoded.length; i++) {
      data[2 * i] = left[i];
      data[2 * i + 1] = right[i];
    }
  }
  return { type: "sample-load", slot, channels, data };
}

/**
 * Sends the recorded factory samples to the scheduler worklet's `port`.
 * Each is first announced as `sample-pending`, so the status channel shows it
 * loading while it downloads and decodes, then sent as `sample-load`, or as
 * `sample-failed` with the reason. Resolves once every recording is sent or
 * has failed. Aborting `signal` stops the downloads.
 */
export function sendSampleBank(ctx, port, samples, signal) {
  const post = load => port.postMessage(load, [load.data.buffer]);
  // FIFO: reserve the whole bank before any download or local transfer starts.
  for (const { slot, frames, channels } of samples) port.postMessage({ type: "sample-pending", slot, frames, channels });
  return Promise.all(samples.map(sample => recording(ctx, sample, signal).then(post, error => {
    port.postMessage({ type: "sample-failed", slot: sample.slot, reason: error instanceof Error ? error.message : String(error) });
  })));
}
