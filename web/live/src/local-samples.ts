import { factoryScalars, SAMPLE_MAX_FRAMES, SAMPLE_STORE_SCALARS } from "./generated/recorded-samples.js";
import type { Draft } from "./authoring";
import type { WorkletMessage } from "./playback-protocol";

export type LocalEntry = Readonly<{ name: string; root: string; file: string }>;
type Recording = Readonly<{ file: string; buffer: AudioBuffer }>;
export type LocalSample = LocalEntry & Readonly<{ midi: number; slot: number }> & (
  | { readonly state: "Missing" }
  | (Recording & { readonly state: "Prepared" | "Loaded" })
);
type Transfer = { id: number; recording: Recording; next?: Recording };
type Receipt = Extract<WorkletMessage, { kind: "sample-receipt" }>;
type SampleChange =
  | { kind: "catalog" }
  | { kind: "closed"; interrupted: ReadonlySet<string> }
  | { kind: "transfer"; name: string; refusal: string | null; queued: boolean };
type Connection = {
  port: MessagePort;
  rate: number;
  transfers: Map<string, Transfer>;
  fail: (message: string) => void;
};

function sendLayout(port: MessagePort, samples: ReadonlyMap<string, LocalSample>) {
  if (!samples.size) return;
  const entries = Array.from(samples.values(), sample => ({
    name: sample.name, root: sample.midi, missing: sample.state === "Missing",
  }));
  port.postMessage({ type: "sample-layout", entries });
}

const rateChanged = "Output rate changed. Reconnect this recording.";

/** The project keeps selected audio. Only outstanding copies belong to a port. */
export class ProjectSamples {
  private readonly assets = new Map<string, LocalSample>();
  private connection?: Connection;
  private nextTransfer = 0;
  private observer?: (change: SampleChange) => void;

  constructor(private readonly plannedRate?: number) {}

  get entries(): ReadonlyMap<string, LocalSample> { return this.assets; }

  observe(observer: (change: SampleChange) => void, signal: AbortSignal): void {
    this.observer = observer;
    signal.addEventListener("abort", () => {
      if (this.observer === observer) this.observer = undefined;
    }, { once: true });
  }

  buffer(name: string): AudioBuffer {
    const asset = this.assets.get(name);
    if (!asset || asset.state === "Missing") throw new Error(`Reconnect ${name} in Local samples`);
    return asset.buffer;
  }

  register(draft: Draft, entries: readonly (LocalEntry & { buffer?: AudioBuffer })[]): void {
    if (!entries.length) return;
    const additions = draft.declare(entries);
    for (const entry of additions) {
      const { buffer, ...metadata } = entry;
      const sample = { ...metadata, root: entry.root.trim() };
      this.assets.set(entry.name, buffer ? { ...sample, state: "Prepared", buffer } : { ...sample, state: "Missing" });
    }
    const link = this.connection;
    try {
      if (!link) return;
      try {
        sendLayout(link.port, this.assets);
      } catch (error) {
        const message = `Samples registered. Press Play to reconnect: ${error instanceof Error ? error.message : error}`;
        link.fail(message);
        throw new Error(message);
      }
      for (const entry of additions) {
        if (entry.buffer) this.send(link, entry, { file: entry.file, buffer: entry.buffer });
      }
    } finally {
      // Views follow the committed revision, even when the graph was retired.
      this.observer?.({ kind: "catalog" });
    }
  }

  async load(draft: Draft, entry: LocalEntry, file: File, signal: AbortSignal): Promise<"Prepared" | "Queued"> {
    let rate = this.connection?.rate ?? this.plannedRate;
    if (rate === undefined) {
      const probe = new AudioContext();
      rate = probe.sampleRate;
      await probe.close();
    }
    const buffer = await prepareLocal(file, rate, signal);
    signal.throwIfAborted();
    const link = this.connection;
    const { name } = entry;
    if (link && link.rate !== buffer.sampleRate) throw new Error(rateChanged);
    if (!fitsSelection(this.assets, link?.transfers, name, buffer)) throw new Error(`Sample memory limit exceeded by ${name}`);
    const current = this.assets.get(name);
    const recording = { buffer, file: file.name };
    if (!current) this.register(draft, [{ ...entry, ...recording }]);
    else if (link) this.send(link, current, recording);
    else this.assets.set(name, { ...current, ...recording, state: "Prepared" });
    return link ? "Queued" : "Prepared";
  }

  connect(port: MessagePort, rate: number, fail: Connection["fail"]): void {
    const link: Connection = { port, rate, fail, transfers: new Map() };
    sendLayout(port, this.assets);
    for (const sample of this.assets.values()) {
      if (sample.state === "Missing") continue;
      try {
        this.send(link, sample, sample);
      } catch (error) {
        const reason = error instanceof Error ? error.message : String(error);
        port.postMessage({ type: "sample-failed", slot: sample.slot, reason });
        this.observer?.({ kind: "transfer", name: sample.name, refusal: reason, queued: false });
      }
    }
    this.connection = link;
  }

  disconnect(port: MessagePort): void {
    const link = this.connection;
    if (link?.port !== port) return;
    this.connection = undefined;
    for (const [name, sample] of this.assets) {
      if (sample.state === "Loaded") this.assets.set(name, { ...sample, state: "Prepared" });
    }
    this.observer?.({ kind: "closed", interrupted: new Set(link.transfers.keys()) });
  }

  private send(link: Connection, { name, slot }: Pick<LocalSample, "name" | "slot">, recording: Recording): void {
    if (recording.buffer.sampleRate !== link.rate) throw new Error(rateChanged);
    const pending = link.transfers.get(name);
    if (pending) {
      pending.next = recording;
      return;
    }
    const data = recording.buffer.getChannelData(0).slice();
    const id = ++this.nextTransfer;
    link.port.postMessage({ type: "sample-load", channels: 1, slot, id, data }, [data.buffer]);
    link.transfers.set(name, { id, recording });
  }

  receive(message: Receipt): boolean {
    const link = this.connection;
    if (!link) return false;
    const result = settleTransfer(this.assets, link.transfers, message);
    if (!result) return false;
    const { name } = message;
    link.transfers.delete(name);
    this.assets.set(name, result.sample);
    let refusal = message.refusal;
    if (result.next) {
      try {
        this.send(link, result.sample, result.next);
      } catch (error) {
        refusal = error instanceof Error ? error.message : String(error);
      }
    }
    this.observer?.({ kind: "transfer", name, refusal, queued: link.transfers.has(name) });
    return true;
  }
}

/** Only a matching receipt retires a transfer. A refusal still frees the queue. */
export function settleTransfer(
  samples: ReadonlyMap<string, LocalSample>, transfers: ReadonlyMap<string, Transfer>,
  { name, id, refusal }: Receipt,
) {
  const transfer = transfers.get(name);
  if (transfer?.id !== id) return null;
  const current = samples.get(name)!;
  const sample: LocalSample = refusal === null
    ? { ...current, ...transfer.recording, state: "Loaded" }
    : current;
  return { sample, next: transfer.next };
}

// The page budgets one selection per name, including any possible winner of
// an outstanding transfer. Only rate-compatible PCM can enter the new store.
export function fitsSelection(
  samples: ReadonlyMap<string, LocalSample>, transfers: ReadonlyMap<string, Transfer> | undefined,
  name: string, buffer: AudioBuffer,
): boolean {
  const rate = buffer.sampleRate;
  let frames = factoryScalars(rate) + buffer.length;
  let retained = buffer.length;
  for (const [key, sample] of samples) {
    if (key === name) continue;
    const transfer = transfers?.get(key);
    const current = sample.state === "Missing" ? undefined : sample.buffer;
    const queued = Math.max(transfer?.recording.buffer.length ?? 0, transfer?.next?.buffer.length ?? 0);
    retained += Math.max(current?.length ?? 0, queued);
    frames += Math.max(current?.sampleRate === rate ? current.length : 0, queued);
  }
  return Math.max(frames, retained) <= SAMPLE_STORE_SCALARS;
}

/** One worker per selection: cancellation also releases the decoder's scratch memory. */
async function prepareLocal(file: File, rate: number, signal: AbortSignal): Promise<AudioBuffer> {
  if (file.size > 32 * 1024 * 1024) throw new Error("Recording exceeds 32 MiB");
  // WebKit can reject a cached worker script under COEP. Load its code once
  // on demand and start each decoder from a fresh, page-owned blob URL.
  const { default: RecordingWorker } = await import("./recording-worker.ts?worker&inline");
  signal.throwIfAborted();
  const worker = new RecordingWorker();
  const lifetime = new AbortController();
  try {
    const pcm = await new Promise<Float32Array<ArrayBuffer>>((resolve, reject) => {
      signal.addEventListener("abort", () => reject(signal.reason), { signal: lifetime.signal });
      worker.onerror = event => reject(new Error(event.message || "Recording decoder failed to start"));
      worker.onmessage = ({ data }: MessageEvent<Float32Array<ArrayBuffer> | string>) => {
        if (typeof data === "string") reject(new Error(data));
        else resolve(data);
      };
      worker.postMessage({ file, rate });
    });
    if (pcm.length > SAMPLE_MAX_FRAMES) throw new Error(`Recording exceeds ${SAMPLE_MAX_FRAMES.toLocaleString("en-US")} frames after conversion`);
    const buffer = new AudioBuffer({ numberOfChannels: 1, length: pcm.length, sampleRate: rate });
    buffer.copyToChannel(pcm, 0);
    return buffer;
  } finally {
    lifetime.abort();
    worker.terminate();
  }
}
