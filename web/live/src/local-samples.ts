import { factoryScalars, SAMPLE_STORE_SCALARS } from "./generated/recorded-samples.js";
import type { ChannelPolicy } from "./generated/authoring.js";
import type { PreparedRecording } from "./recording-worker";
import type { Draft } from "./authoring";
import type { WorkletMessage } from "./playback-protocol";

export type LocalEntry = Readonly<{ name: string; root: string; file: string; policy: ChannelPolicy }>;
type Recording = Readonly<{ file: string; audio: PreparedRecording }>;
export type LocalSample = LocalEntry & Readonly<{ midi: number; slot: number; audio?: PreparedRecording }>;
type Transfer = { id: number; recording: Recording; next?: Recording };
type Receipt = Extract<WorkletMessage, { kind: "sample-receipt" }>;
type SampleChange =
  | { kind: "catalog" }
  | { kind: "closed"; interrupted: ReadonlySet<string> }
  | { kind: "transfer"; name: string; refusal: string | null; queued: boolean };

const rateChanged = "Output rate changed. Reconnect this recording.";

class SampleSession {
  readonly installed = new Map<string, PreparedRecording>();
  readonly transfers = new Map<string, Transfer>();

  constructor(
    readonly port: MessagePort, readonly rate: number, readonly fail: (message: string) => void,
    private readonly nextId: () => number,
  ) {}

  sendLayout(samples: ReadonlyMap<string, LocalSample>) {
    if (!samples.size) return;
    const entries = Array.from(samples.values(), ({ name, midi, audio }) => ({ name, root: midi, missing: !audio }));
    this.port.postMessage({ type: "sample-layout", entries });
  }

  send({ name, slot }: LocalSample, recording: Recording) {
    if (recording.audio.sampleRate !== this.rate) throw new Error(rateChanged);
    const pending = this.transfers.get(name);
    if (pending) {
      pending.next = recording;
      return;
    }
    // Only detach the port's copy. The project keeps the original for preview and replay.
    const { channels, pcm } = recording.audio;
    const data = pcm.slice();
    const id = this.nextId();
    this.port.postMessage({ type: "sample-load", slot, id, channels, data }, [data.buffer]);
    this.transfers.set(name, { id, recording });
  }

  // A refusal retires the transfer without disturbing an earlier installation.
  settle({ name, id, refusal }: Receipt) {
    const transfer = this.transfers.get(name);
    if (transfer?.id !== id) return;
    this.transfers.delete(name);
    if (refusal === null) this.installed.set(name, transfer.recording.audio);
    return transfer;
  }
}

export class ProjectSamples {
  private readonly assets = new Map<string, LocalSample>();
  private session?: SampleSession;
  private nextTransfer = 0;
  private observer?: (change: SampleChange) => void;

  constructor(private readonly plannedRate?: number) {}

  get entries(): ReadonlyMap<string, LocalSample> { return this.assets; }

  state({ name, audio }: LocalSample) {
    if (!audio) return "Missing";
    return this.session?.installed.get(name) === audio ? "Loaded" : "Prepared";
  }

  observe(observer: (change: SampleChange) => void, signal: AbortSignal): void {
    this.observer = observer;
    signal.addEventListener("abort", () => {
      if (this.observer === observer) this.observer = undefined;
    }, { once: true });
  }

  recording(name: string): PreparedRecording {
    const asset = this.assets.get(name);
    if (!asset?.audio) throw new Error(`Reconnect ${name} in Local samples`);
    return asset.audio;
  }

  register(draft: Draft, entries: readonly (LocalEntry & { audio?: PreparedRecording })[]): void {
    if (!entries.length) return;
    const additions = draft.declare(entries);
    for (const entry of additions) {
      this.assets.set(entry.name, { ...entry, root: entry.root.trim() });
    }
    const session = this.session;
    try {
      if (!session) return;
      try {
        session.sendLayout(this.assets);
      } catch (error) {
        const message = `Samples registered. Press Play to reconnect: ${error instanceof Error ? error.message : error}`;
        session.fail(message);
        throw new Error(message);
      }
      for (const entry of additions) {
        if (entry.audio) session.send(entry, { file: entry.file, audio: entry.audio });
      }
    } finally {
      // Views follow the committed revision, even when the graph was retired.
      this.observer?.({ kind: "catalog" });
    }
  }

  async load(draft: Draft, entry: Pick<LocalEntry, "name" | "root">, file: File, signal: AbortSignal): Promise<"Prepared" | "Queued"> {
    let rate = this.session?.rate ?? this.plannedRate;
    if (rate === undefined) {
      const probe = new AudioContext();
      rate = probe.sampleRate;
      await probe.close();
    }
    const { name } = entry;
    const policy = this.assets.get(name)?.policy ?? "preserve";
    const audio = await prepareLocal(file, rate, policy, signal);
    signal.throwIfAborted();
    return this.select(draft, entry, { audio, file: file.name });
  }

  select(draft: Draft, { name, root }: Pick<LocalEntry, "name" | "root">, recording: Recording) {
    const session = this.session;
    const { audio } = recording;
    if (session && session.rate !== audio.sampleRate) throw new Error(rateChanged);
    if (!fitsSelection(this.assets, session?.transfers, name, audio)) throw new Error(`Sample memory limit exceeded by ${name}`);
    const current = this.assets.get(name);
    if (!current) this.register(draft, [{ name, root, policy: "preserve", ...recording }]);
    else if (session) session.send(current, recording);
    else this.assets.set(name, { ...current, ...recording });
    return session ? "Queued" : "Prepared";
  }

  connect(port: MessagePort, rate: number, fail: (message: string) => void): void {
    // IDs must not repeat when a graph is replaced.
    const session = new SampleSession(port, rate, fail, () => ++this.nextTransfer);
    session.sendLayout(this.assets);
    for (const sample of this.assets.values()) {
      if (!sample.audio) continue;
      try {
        session.send(sample, { file: sample.file, audio: sample.audio });
      } catch (error) {
        const reason = error instanceof Error ? error.message : String(error);
        port.postMessage({ type: "sample-failed", slot: sample.slot, reason });
        this.observer?.({ kind: "transfer", name: sample.name, refusal: reason, queued: false });
      }
    }
    this.session = session;
  }

  disconnect(port: MessagePort): void {
    const session = this.session;
    if (session?.port !== port) return;
    this.session = undefined;
    this.observer?.({ kind: "closed", interrupted: new Set(session.transfers.keys()) });
  }

  receive(message: Receipt): boolean {
    const session = this.session;
    const transfer = session?.settle(message);
    if (!session || !transfer) return false;
    const { name } = message;
    const current = this.assets.get(name)!;
    const { audio, file } = transfer.recording;
    if (message.refusal === null && (current.audio !== audio || current.file !== file)) {
      this.assets.set(name, { ...current, audio, file });
    }
    let refusal = message.refusal;
    if (transfer.next) {
      try {
        session.send(current, transfer.next);
      } catch (error) {
        refusal = error instanceof Error ? error.message : String(error);
      }
    }
    this.observer?.({ kind: "transfer", name, refusal, queued: session.transfers.has(name) });
    return true;
  }
}

// The page budgets one selection per name, including any possible winner of
// an outstanding transfer. Only rate-compatible PCM can enter the new store.
function fitsSelection(
  samples: ReadonlyMap<string, LocalSample>, transfers: ReadonlyMap<string, Transfer> | undefined,
  name: string, audio: PreparedRecording,
): boolean {
  const rate = audio.sampleRate;
  let retained = audio.pcm.length;
  let store = factoryScalars(rate) + retained;
  for (const [key, sample] of samples) {
    if (key === name) continue;
    const transfer = transfers?.get(key);
    const current = sample.audio;
    const queued = Math.max(transfer?.recording.audio.pcm.length ?? 0, transfer?.next?.audio.pcm.length ?? 0);
    retained += Math.max(current?.pcm.length ?? 0, queued);
    store += Math.max(current?.sampleRate === rate ? current.pcm.length : 0, queued);
  }
  return Math.max(store, retained) <= SAMPLE_STORE_SCALARS;
}

/** One worker per selection: cancellation also releases the decoder's scratch memory. */
async function prepareLocal(file: File, rate: number, policy: ChannelPolicy, signal: AbortSignal): Promise<PreparedRecording> {
  if (file.size > 32 * 1024 * 1024) throw new Error("Recording exceeds 32 MiB");
  // WebKit can reject a cached worker script under COEP. Load its code once
  // on demand and start each decoder from a fresh, page-owned blob URL.
  const { default: RecordingWorker } = await import("./recording-worker.ts?worker&inline");
  signal.throwIfAborted();
  const worker = new RecordingWorker();
  const lifetime = new AbortController();
  try {
    return await new Promise<PreparedRecording>((resolve, reject) => {
      signal.addEventListener("abort", () => reject(signal.reason), { signal: lifetime.signal });
      worker.onerror = event => reject(new Error(event.message || "Recording decoder failed to start"));
      worker.onmessage = ({ data }: MessageEvent<PreparedRecording | string>) => {
        if (typeof data === "string") reject(new Error(data));
        else resolve(data);
      };
      worker.postMessage({ file, rate, policy });
    });
  } finally {
    lifetime.abort();
    worker.terminate();
  }
}
