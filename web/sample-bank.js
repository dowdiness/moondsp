// The built-in sample bank's recordings (ADR-0026), served as 48 kHz mono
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
async function recording(ctx, name, signal) {
  const decoded = await decodeRecordedSample(ctx, name, signal);
  const data = new Float32Array(decoded.length);
  decoded.copyFromChannel(data, 0);
  return { type: "sample-load", name, data };
}

/**
 * Sends the given recorded sample `names` to the scheduler worklet's `port`.
 * Each is first announced as `sample-pending`, so the status channel shows it
 * loading while it downloads and decodes, then sent as `sample-load`, or as
 * `sample-failed` with the reason. Resolves once every recording is sent or
 * has failed. Aborting `signal` stops the downloads.
 */
export function sendSampleBank(ctx, port, names, signal) {
  const post = load => port.postMessage(load, [load.data.buffer]);
  for (const name of names) port.postMessage({ type: "sample-pending", name });
  return Promise.all(names.map(name => recording(ctx, name, signal).then(post, error => {
    port.postMessage({ type: "sample-failed", name, reason: error instanceof Error ? error.message : String(error) });
  })));
}
