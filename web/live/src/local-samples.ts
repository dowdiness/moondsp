import { factoryScalars, SAMPLE_STORE_SCALARS } from "./generated/recorded-samples.js";
import type { ChannelPolicy } from "./generated/authoring.js";
import type { PreparedRecording } from "./recording-worker";
import type { Draft } from "./authoring";
import type { WorkletMessage } from "./playback-protocol";

export type LocalEntry = Readonly<{ name: string; root: string; file: string; policy: ChannelPolicy }>;
type Recording = Readonly<{ file: string; audio: PreparedRecording }>;
export type LocalSample = LocalEntry & Readonly<{ midi: number; slot: number; audio?: PreparedRecording }>;
type Receipt = Extract<WorkletMessage, { kind: "sample-receipt" }>;
type SampleChange =
  | { kind: "catalog" }
  | { kind: "closed"; interrupted: ReadonlySet<string> }
  | { kind: "transfer"; name: string; refusal: string | null; queued: boolean };

type InFlight = Readonly<{ id: number; recording: Recording }>;
type SessionSlot = {
  /** Last recording acknowledged by a successful receipt in this session. */
  acknowledged?: Recording;
  /** The single transfer currently in flight to the worklet. */
  inFlight?: InFlight;
  /** At most one latest superseding replacement waiting behind `inFlight`. */
  pending?: Recording;
};
type LoadCommand = Readonly<{ slot: number; id: number; recording: Recording }>;
type SettleOutcome = Readonly<{
  acknowledged?: Recording;
  refusal: string | null;
  next?: LoadCommand;
  queued: boolean;
}>;

const rateChanged = "Output rate changed. Reconnect this recording.";

function postLayout(port: MessagePort, samples: ReadonlyMap<string, LocalSample>) {
  if (!samples.size) return;
  const entries = Array.from(samples.values(), ({ name, midi, audio }) => ({ name, root: midi, missing: !audio }));
  port.postMessage({ type: "sample-layout", entries });
}

function postLoad(port: MessagePort, { slot, id, recording }: LoadCommand) {
  // Only detach the port's copy. The project keeps the original for preview and replay.
  const { channels, pcm } = recording.audio;
  const data = pcm.slice();
  port.postMessage({ type: "sample-load", slot, id, channels, data }, [data.buffer]);
}

/**
 * Sole owner of per-session transfer and installation state on the page side.
 * Decides state transitions and returns port commands without performing I/O
 * or UI notification directly.
 */
class SampleSession {
  private readonly slots = new Map<string, SessionSlot>();

  constructor(
    readonly port: MessagePort,
    readonly rate: number,
    readonly fail: (message: string) => void,
    private readonly nextId: () => number,
  ) {}

  isInstalled(name: string, audio: PreparedRecording): boolean {
    return this.slots.get(name)?.acknowledged?.audio === audio;
  }

  interruptedNames(): Set<string> {
    const names = new Set<string>();
    for (const [name, state] of this.slots) {
      if (state.inFlight) names.add(name);
    }
    return names;
  }

  maxQueuedScalars(name: string): number {
    const state = this.slots.get(name);
    return Math.max(
      state?.inFlight?.recording.audio.pcm.length ?? 0,
      state?.pending?.audio.pcm.length ?? 0,
    );
  }

  enqueue({ name, slot }: LocalSample, recording: Recording): LoadCommand | null {
    if (recording.audio.sampleRate !== this.rate) throw new Error(rateChanged);
    let state = this.slots.get(name);
    if (!state) {
      state = {};
      this.slots.set(name, state);
    }
    if (state.inFlight) {
      state.pending = recording;
      return null;
    }
    const id = this.nextId();
    state.inFlight = { id, recording };
    return { slot, id, recording };
  }

  // A refusal retires the transfer without disturbing an earlier installation.
  settle({ name, id, refusal }: Receipt, slot: number): SettleOutcome | null {
    const state = this.slots.get(name);
    const completed = state?.inFlight;
    if (!state || completed?.id !== id) return null;
    state.inFlight = undefined;
    const acknowledged = refusal === null ? completed.recording : undefined;
    if (acknowledged) state.acknowledged = acknowledged;

    let next: LoadCommand | undefined;
    if (state.pending) {
      const pending = state.pending;
      state.pending = undefined;
      const nextId = this.nextId();
      state.inFlight = { id: nextId, recording: pending };
      next = { slot, id: nextId, recording: pending };
    }
    return { acknowledged, refusal, next, queued: state.inFlight !== undefined };
  }
}

export class ProjectSamples {
  /** Recordings selected/acknowledged by the project (distinct from session installation). */
  private readonly assets = new Map<string, LocalSample>();
  private session?: SampleSession;
  private nextTransfer = 0;
  private observer?: (change: SampleChange) => void;

  constructor(private readonly plannedRate?: number) {}

  get entries(): ReadonlyMap<string, LocalSample> { return this.assets; }

  state({ name, audio }: LocalSample) {
    if (!audio) return "Missing";
    return this.session?.isInstalled(name, audio) ? "Loaded" : "Prepared";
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
      const commands: LoadCommand[] = [];
      for (const entry of additions) {
        if (entry.audio) {
          const command = session.enqueue(entry, { file: entry.file, audio: entry.audio });
          if (command) commands.push(command);
        }
      }
      try {
        postLayout(session.port, this.assets);
      } catch (error) {
        const message = `Samples registered. Press Play to reconnect: ${error instanceof Error ? error.message : error}`;
        session.fail(message);
        throw new Error(message);
      }
      for (const command of commands) postLoad(session.port, command);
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
    if (!fitsSelection(this.assets, session, name, audio)) throw new Error(`Sample memory limit exceeded by ${name}`);
    const current = this.assets.get(name);
    if (!current) {
      this.register(draft, [{ name, root, policy: "preserve", ...recording }]);
    } else if (session) {
      const command = session.enqueue(current, recording);
      if (command) postLoad(session.port, command);
    } else {
      this.assets.set(name, { ...current, ...recording });
    }
    return session ? "Queued" : "Prepared";
  }

  connect(port: MessagePort, rate: number, fail: (message: string) => void): void {
    // IDs must not repeat when a graph is replaced.
    const session = new SampleSession(port, rate, fail, () => ++this.nextTransfer);
    const commands: LoadCommand[] = [];
    const failures: { slot: number; name: string; reason: string }[] = [];
    for (const sample of this.assets.values()) {
      if (!sample.audio) continue;
      if (sample.audio.sampleRate !== rate) {
        failures.push({ slot: sample.slot, name: sample.name, reason: rateChanged });
        continue;
      }
      const command = session.enqueue(sample, { file: sample.file, audio: sample.audio });
      if (command) commands.push(command);
    }
    this.session = session;
    postLayout(port, this.assets);
    for (const command of commands) postLoad(port, command);
    for (const { slot, name, reason } of failures) {
      port.postMessage({ type: "sample-failed", slot, reason });
      this.observer?.({ kind: "transfer", name, refusal: reason, queued: false });
    }
  }

  disconnect(port: MessagePort): void {
    const session = this.session;
    if (session?.port !== port) return;
    this.session = undefined;
    this.observer?.({ kind: "closed", interrupted: session.interruptedNames() });
  }

  receive(message: Receipt): boolean {
    const session = this.session;
    if (!session) return false;
    const current = this.assets.get(message.name);
    if (!current) return false;
    const outcome = session.settle(message, current.slot);
    if (!outcome) return false;
    if (outcome.acknowledged) {
      const { audio, file } = outcome.acknowledged;
      if (current.audio !== audio || current.file !== file) {
        this.assets.set(message.name, { ...current, audio, file });
      }
    }
    if (outcome.next) postLoad(session.port, outcome.next);
    this.observer?.({ kind: "transfer", name: message.name, refusal: outcome.refusal, queued: outcome.queued });
    return true;
  }
}

// The page budgets one selection per name, including any possible winner of
// an outstanding transfer. Only rate-compatible PCM can enter the new store.
function fitsSelection(
  samples: ReadonlyMap<string, LocalSample>,
  session: SampleSession | undefined,
  name: string,
  audio: PreparedRecording,
): boolean {
  const rate = audio.sampleRate;
  let retained = audio.pcm.length;
  let store = factoryScalars(rate) + retained;
  for (const [key, sample] of samples) {
    if (key === name) continue;
    const current = sample.audio;
    const queued = session?.maxQueuedScalars(key) ?? 0;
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
