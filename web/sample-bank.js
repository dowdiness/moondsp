// The built-in sample bank's recordings (ADR-0026), served as 48 kHz mono
// FLAC files under /samples/vcsl/ (see SOURCE.md there), which
// `decodeAudioData` decodes and resamples to the context's rate. Each name is
// one from `@score.Sample`; the engine knows each sample's root pitch
// (`@score.Sample::root_pitch`).

/** The recorded bank samples, each served as `/samples/vcsl/<name>.flac`. */
const RECORDINGS = [
  "piano_c2", "piano_c4", "piano_c6", "upright_a4",
  "mbira_e3", "mbira_b4", "mbira_fs5", "kalimba_cs5", "kalimba_g5",
];

const RECORDED_SET = new Set(RECORDINGS);

/** Whether `name` is backed by a recorded `/samples/vcsl/<name>.flac` asset. */
export function hasRecordedSample(name) {
  return RECORDED_SET.has(name);
}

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
 * Sends the bank's recordings to the scheduler worklet's `port`. Each is
 * first announced as `sample-pending`, so the status channel shows it
 * loading while it downloads and decodes, then sent
 * as `sample-load`, or as `sample-failed` with the reason. Resolves once every
 * recording is sent or has failed. Aborting `signal` stops the downloads.
 */
export function sendSampleBank(ctx, port, signal) {
  const post = load => port.postMessage(load, [load.data.buffer]);
  for (const name of RECORDINGS) port.postMessage({ type: "sample-pending", name });
  return Promise.all(RECORDINGS.map(name => recording(ctx, name, signal).then(post, error => {
    port.postMessage({ type: "sample-failed", name, reason: error instanceof Error ? error.message : String(error) });
  })));
}
