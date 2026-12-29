import { factoryScalars, SAMPLE_STORE_SCALARS } from "./generated/recorded-samples.js";
import type { ChannelPolicy } from "./generated/authoring.js";
import type { PreparedRecording } from "./recording-worker";
import type { Draft } from "./authoring";
import type { SampleEntry, SampleReport } from "../../sample-loader.js";

export type LocalEntry = Readonly<{ name: string; root: string; file: string; policy: ChannelPolicy }>;
type Recording = Readonly<{ file: string; audio: PreparedRecording }>;
export type LocalSample = LocalEntry & Readonly<{ midi: number; slot: number; audio?: PreparedRecording }>;
type Receipt = Extract<SampleReport, { type: "sample-receipt" }>;
type SampleChange =
  | { kind: "catalog" }
  | { kind: "closed"; interrupted: ReadonlySet<string> }
  | { kind: "transfer"; name: string; refusal: string | null; queued: boolean };

type InFlight = Readonly<{ id: number; recording: Recording }>;
type ActiveTransfer = {
  /** The single transfer currently in flight to the engine. */
  inFlight: InFlight;
  /** At most one latest superseding replacement waiting behind `inFlight`. */
  pending?: Recording;
};
type SessionSlot = {
  /** Last PCM buffer acknowledged by a successful receipt in this session. */
  acknowledged?: PreparedRecording;
  /** Active transfer state; `pending` cannot exist without `inFlight`. */
  active?: ActiveTransfer;
};
type LoadCommand = Readonly<{ name: string; slot: number; id: number; recording: Recording }>;
type SettleOutcome = Readonly<{
  acknowledged?: Recording;
  refusal: string | null;
  next?: LoadCommand;
  queued: boolean;
}>;
/** The way to the engine. */
export type EnginePort = Readonly<{ postMessage(message: unknown, transfer?: Transferable[]): void }>;
type Connection = Readonly<{
  port: EnginePort;
  fail: (message: string) => void;
  transfers: TransferSession;
}>;

const rateChanged = "Output rate changed. Reconnect this recording.";

/** What the engine is told about the samples, in the order of their slots. */
export function sampleLayout(samples: ReadonlyMap<string, LocalSample>): SampleEntry[] {
  return Array.from(samples.values(), ({ name, midi, audio }) => ({ name, root: midi, missing: !audio }));
}

function postLayout(port: EnginePort, samples: ReadonlyMap<string, LocalSample>) {
  if (samples.size) port.postMessage({ type: "sample-layout", entries: sampleLayout(samples) });
}

function sendLoad({ port, transfers }: Connection, { name, slot, id, recording }: LoadCommand) {
  // Only detach the port's copy. The project keeps the original for preview and replay.
  const { channels, pcm } = recording.audio;
  const data = pcm.slice();
  try {
    port.postMessage({ type: "sample-load", slot, id, channels, data }, [data.buffer]);
  } catch (error) {
    transfers.abort(name, id);
    throw error;
  }
}

/**
 * Pure per-session transfer and installation state machine on the page side.
 * Owns `{ acknowledged, active: { inFlight, pending? } }` per sample name and
 * returns port commands without holding `MessagePort` or notifying views.
 */
class TransferSession {
  private readonly slots = new Map<string, SessionSlot>();

  constructor(
    readonly rate: number,
    private readonly nextId: () => number,
  ) {}

  isInstalled(name: string, audio: PreparedRecording): boolean {
    return this.slots.get(name)?.acknowledged === audio;
  }

  interruptedNames(): Set<string> {
    const names = new Set<string>();
    for (const [name, state] of this.slots) {
      if (state.active) names.add(name);
    }
    return names;
  }

  maxQueuedScalars(name: string): number {
    const active = this.slots.get(name)?.active;
    if (!active) return 0;
    return Math.max(
      active.inFlight.recording.audio.pcm.length,
      active.pending?.audio.pcm.length ?? 0,
    );
  }

  enqueue({ name, slot }: LocalSample, recording: Recording): LoadCommand | null {
    let state = this.slots.get(name);
    if (!state) {
      state = {};
      this.slots.set(name, state);
    }
    if (state.active) {
      state.active.pending = recording;
      return null;
    }
    const id = this.nextId();
    state.active = { inFlight: { id, recording } };
    return { name, slot, id, recording };
  }

  abort(name: string, id: number): void {
    const state = this.slots.get(name);
    if (state?.active?.inFlight.id === id) state.active = undefined;
  }

  // A refusal retires the transfer without disturbing an earlier installation.
  settle({ name, id, refusal }: Receipt, slot: number): SettleOutcome | null {
    const state = this.slots.get(name);
    const active = state?.active;
    if (!state || active?.inFlight.id !== id) return null;
    const completed = active.inFlight.recording;
    const acknowledged = refusal === null ? completed : undefined;
    if (acknowledged) state.acknowledged = acknowledged.audio;

    if (active.pending) {
      const pending = active.pending;
      const nextId = this.nextId();
      state.active = { inFlight: { id: nextId, recording: pending } };
      return {
        acknowledged,
        refusal,
        next: { name, slot, id: nextId, recording: pending },
        queued: true,
      };
    }
    state.active = undefined;
    return { acknowledged, refusal, queued: false };
  }
}

export class ProjectSamples {
  /** Recordings selected/acknowledged by the project (distinct from session installation). */
  private readonly assets = new Map<string, LocalSample>();
  private connection?: Connection;
  private nextTransfer = 0;
  private observer?: (change: SampleChange) => void;

  constructor(private readonly plannedRate?: number) {}

  get entries(): ReadonlyMap<string, LocalSample> { return this.assets; }

  state({ name, audio }: LocalSample) {
    if (!audio) return "Missing";
    return this.connection?.transfers.isInstalled(name, audio) ? "Loaded" : "Prepared";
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

  register(draft: Pick<Draft, "declare">, entries: readonly (LocalEntry & { audio?: PreparedRecording })[]): void {
    if (!entries.length) return;
    const connection = this.connection;
    if (connection) {
      for (const entry of entries) {
        if (entry.audio && entry.audio.sampleRate !== connection.transfers.rate) {
          throw new Error(rateChanged);
        }
      }
    }
    const additions = draft.declare(entries);
    for (const entry of additions) {
      this.assets.set(entry.name, { ...entry, root: entry.root.trim() });
    }
    try {
      if (!connection) return;
      const commands: LoadCommand[] = [];
      for (const entry of additions) {
        if (entry.audio) {
          const command = connection.transfers.enqueue(entry, { file: entry.file, audio: entry.audio });
          if (command) commands.push(command);
        }
      }
      try {
        postLayout(connection.port, this.assets);
      } catch (error) {
        for (const command of commands) connection.transfers.abort(command.name, command.id);
        const message = `Samples registered. Press Play to reconnect: ${error instanceof Error ? error.message : error}`;
        connection.fail(message);
        throw new Error(message);
      }
      for (const command of commands) sendLoad(connection, command);
    } finally {
      // Views follow the committed revision, even when the graph was retired.
      this.observer?.({ kind: "catalog" });
    }
  }

  async load(draft: Pick<Draft, "declare">, entry: Pick<LocalEntry, "name" | "root">, file: File, signal: AbortSignal): Promise<"Prepared" | "Queued"> {
    let rate = this.connection?.transfers.rate ?? this.plannedRate;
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

  select(draft: Pick<Draft, "declare">, { name, root }: Pick<LocalEntry, "name" | "root">, recording: Recording) {
    const connection = this.connection;
    const { audio } = recording;
    if (connection && connection.transfers.rate !== audio.sampleRate) throw new Error(rateChanged);
    if (!fitsSelection(this.assets, connection?.transfers, name, audio)) {
      throw new Error(`Sample memory limit exceeded by ${name}`);
    }
    const current = this.assets.get(name);
    if (!current) {
      this.register(draft, [{ name, root, policy: "preserve", ...recording }]);
    } else if (connection) {
      const command = connection.transfers.enqueue(current, recording);
      if (command) sendLoad(connection, command);
    } else {
      this.assets.set(name, { ...current, ...recording });
    }
    return connection ? "Queued" : "Prepared";
  }

  connect(port: EnginePort, rate: number, fail: (message: string) => void): void {
    // IDs must not repeat when a graph is replaced.
    const transfers = new TransferSession(rate, () => ++this.nextTransfer);
    const connection: Connection = { port, fail, transfers };
    const commands: LoadCommand[] = [];
    const failures: { slot: number; name: string; reason: string }[] = [];
    for (const sample of this.assets.values()) {
      if (!sample.audio) continue;
      if (sample.audio.sampleRate !== rate) {
        failures.push({ slot: sample.slot, name: sample.name, reason: rateChanged });
        continue;
      }
      const command = transfers.enqueue(sample, { file: sample.file, audio: sample.audio });
      if (command) commands.push(command);
    }
    this.connection = connection;
    postLayout(port, this.assets);
    for (const command of commands) {
      try {
        sendLoad(connection, command);
      } catch (error) {
        const reason = error instanceof Error ? error.message : String(error);
        failures.push({ slot: command.slot, name: command.name, reason });
      }
    }
    for (const { slot, name, reason } of failures) {
      port.postMessage({ type: "sample-failed", slot, reason });
      this.observer?.({ kind: "transfer", name, refusal: reason, queued: false });
    }
  }

  disconnect(port: EnginePort): void {
    const connection = this.connection;
    if (connection?.port !== port) return;
    this.connection = undefined;
    this.observer?.({ kind: "closed", interrupted: connection.transfers.interruptedNames() });
  }

  receive(message: Receipt): boolean {
    const connection = this.connection;
    if (!connection) return false;
    const current = this.assets.get(message.name);
    if (!current) return false;
    const outcome = connection.transfers.settle(message, current.slot);
    if (!outcome) return false;
    if (outcome.acknowledged) {
      const { audio, file } = outcome.acknowledged;
      if (current.audio !== audio || current.file !== file) {
        this.assets.set(message.name, { ...current, audio, file });
      }
    }
    let refusal = outcome.refusal;
    let queued = outcome.queued;
    if (outcome.next) {
      try {
        sendLoad(connection, outcome.next);
      } catch (error) {
        refusal = error instanceof Error ? error.message : String(error);
        queued = false;
      }
    }
    this.observer?.({ kind: "transfer", name: message.name, refusal, queued });
    return true;
  }
}

// The page budgets one selection per name, including any possible winner of
// an outstanding transfer. Only rate-compatible PCM can enter the new store.
function fitsSelection(
  samples: ReadonlyMap<string, LocalSample>,
  transfers: TransferSession | undefined,
  name: string,
  audio: PreparedRecording,
): boolean {
  const rate = audio.sampleRate;
  let retained = audio.pcm.length;
  let store = factoryScalars(rate) + retained;
  for (const [key, sample] of samples) {
    if (key === name) continue;
    const current = sample.audio;
    const queued = transfers?.maxQueuedScalars(key) ?? 0;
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
