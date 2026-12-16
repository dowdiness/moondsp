// Audio resource owner. Opening produces a capability tied to one playback run;
// score/tempo operations do not exist on a stopped engine.
import { decodeWorkletMessage, type AudioFormat } from "./playback-protocol";
import type { PlaybackInput, SourceProblem } from "./authoring";
import type { Submission } from "./compiler-worker";
import { mailbox } from "./mailbox";
import { createArena, CURRENT_RUN } from "../../score-arena.js";
import type { PlayerReceipt, PlayerSnapshot, RequestId, SampleStatus } from "./playback-protocol";
import { ONSET_BYTES, OnsetRing, SIGNAL_BYTES, SignalRing, type OnsetStatistics } from "../../playback-observations.js";
import { sendSampleBank } from "../../sample-bank.js";
import { recordedBank } from "./generated/recorded-samples.js";
import { loadWasmModule } from "./wasm-module";
import type { ProjectSamples } from "./local-samples";

function abortError(): DOMException {
  return new DOMException("Audio initialization cancelled", "AbortError");
}

// Fetching the engine can stall, and a browser can refuse to run audio that was
// not started inside a user gesture. Either way, a new press can start it.
const STARTUP_DEADLINE_MS = 5000;
function deadlineError(): Error {
  return new Error("Audio did not start within 5 seconds. Press Play again.");
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

function isAbort(error: unknown): boolean {
  return error instanceof DOMException && error.name === "AbortError";
}

function abortable<T>(start: () => Promise<T>, signal: AbortSignal): Promise<T> {
  signal.throwIfAborted();
  const promise = start();
  return new Promise<T>((resolve, reject) => {
    const onAbort = () => reject(signal.reason ?? abortError());
    signal.addEventListener("abort", onAbort, { once: true });
    if (signal.aborted) onAbort();
    void promise.then(value => {
      signal.removeEventListener("abort", onAbort);
      resolve(value);
    }, error => {
      signal.removeEventListener("abort", onAbort);
      reject(error);
    });
  });
}

async function warmUp(module: WebAssembly.Module, signal: AbortSignal): Promise<void> {
  const worker = new Worker(new URL("./warmup-worker.ts", import.meta.url), { type: "module" });
  try {
    await abortable(() => new Promise<void>((resolve, reject) => {
      worker.onmessage = () => resolve();
      worker.onerror = event => {
        event.preventDefault();
        reject(new Error("Audio warmup failed"));
      };
      worker.postMessage(module);
    }), signal);
  } finally {
    worker.terminate();
  }
}

export type AudioStatus =
  | { kind: "idle" } | { kind: "starting" } | { kind: "stopping" }
  | { kind: "running" } | { kind: "error"; message: string };
export type AudioEngineOptions = {
  sampleRate?: number;
  latencyHint?: AudioContextOptions["latencyHint"];
  enableOnsets?: boolean;
};

export type AudioEvent =
  | { kind: "superseded"; id: number }
  | { kind: "problem"; id: number; problem: SourceProblem }
  | { kind: "receipt"; receipt: PlayerReceipt }
  | ({ kind: "status" } & PlayerSnapshot)
  | ({ kind: "samples" } & SampleStatus)
  | { kind: "failed"; message: string };
export type CloseSessionResult = { kind: "closed" } | { kind: "session-expired" };
export type SessionCommandResult = "issued" | "session-expired";

export type { AudioFormat };

/** Web Audio's render quantum when a context does not ask for another, as this engine never does. */
const DEFAULT_RENDER_QUANTUM_FRAMES = 128;

export type AudioSession = Readonly<{
  /** The format this session's audio actually runs in, as its worklet reported. */
  format: AudioFormat;
  close(): Promise<CloseSessionResult>;
  update(id: RequestId, input: PlaybackInput): SessionCommandResult;
  restart(id: RequestId, input: PlaybackInput): SessionCommandResult;
  play(id: RequestId): SessionCommandResult;
  pause(id: RequestId): SessionCommandResult;
}>;
export type OpenSessionResult =
  | { kind: "opened"; session: AudioSession }
  | { kind: "failed"; message: string }
  | { kind: "busy" };

export type OnsetObservation = Readonly<{ fields: readonly number[]; at: number }>;
/** The value a sounding note follows from one authored signal, at listener time `at` (ms). */
export type SignalObservation = Readonly<{ at: number; epoch: number; serial: number; cycles: number; value: number }>;

type Graph = Readonly<{
  compiler: Worker;
  mailbox: ReturnType<typeof mailbox<Submission>>;
  header: Int32Array;
  ctx: AudioContext;
  node: AudioWorkletNode;
  analyser: AnalyserNode;
  onsets: OnsetRing | null;
  /** The format its worklet reported once its player was built. */
  format: AudioFormat;
  signals: SignalRing | null;
}>;
type GraphRun = Readonly<{
  run: symbol;
  graph: Graph;
  deliver: (event: AudioEvent) => void;
}>;
type SessionCommand =
  | Readonly<{ type: "compile"; id: number; restart: boolean; wire: string }>
  | Readonly<{ type: "player-play" | "player-pause"; id: number }>;
type EngineState =
  | { kind: "idle" }
  | { kind: "suspended"; graph: Graph }
  // Cancelling, the deadline, or a failure while starting aborts the attempt.
  | { kind: "opening"; run: symbol; attempt: AbortController }
  | (GraphRun & { kind: "resuming"; attempt: AbortController })
  | (GraphRun & { kind: "active" | "closing" })
  | { kind: "failed"; message: string };

/**
 * Milliseconds to add to audio-context seconds × 1000 to get listener time on
 * the `performance.now()` clock. Timestamp mapping already includes output
 * latency; the fallback adds the reported latency once.
 */
function listenerOffset(ctx: AudioContext, now: number): number {
  const { contextTime = 0, performanceTime = 0 } = ctx.getOutputTimestamp();
  return performanceTime > 0
    ? performanceTime - contextTime * 1000
    : now - ctx.currentTime * 1000 + ((ctx.baseLatency || 0) + (ctx.outputLatency || 0)) * 1000;
}

export class AudioEngine {
  private onsetEpoch = 0;

  get observationGeneration(): number { return this.onsetEpoch; }

  /** Retire queued visuals without changing the transport or accepted score. */
  discardOnsets(): void {
    this.onsetEpoch++;
    const state = this.state;
    if ("graph" in state && state.graph.onsets) {
      state.graph.onsets.read(-1);
      state.graph.signals?.read(-1);
      state.graph.node.port.postMessage({ type: "observe-onsets", onsetGeneration: this.onsetEpoch });
    }
  }

  /** Observed device-time mapping, not a second musical clock. Main thread only. */
  readOnsets(now: number): readonly OnsetObservation[] {
    const state = this.state;
    if (state.kind !== "active" || state.graph.ctx.state !== "running" || !state.graph.onsets) return [];
    const rows = state.graph.onsets.read(this.onsetEpoch);
    if (!rows.length) return [];
    const offset = listenerOffset(state.graph.ctx, now);
    return rows.map(fields => ({ fields, at: offset + fields[0] * 1000 }));
  }

  /** Signal values in the current observation generation, at listener time. Main thread only. */
  readSignals(now: number): readonly SignalObservation[] {
    const state = this.state;
    if (state.kind !== "active" || state.graph.ctx.state !== "running" || !state.graph.signals) return [];
    const rows = state.graph.signals.read(this.onsetEpoch);
    if (!rows.length) return [];
    const offset = listenerOffset(state.graph.ctx, now);
    return rows.map(([time, epoch, serial, cycles, value]) => ({ at: offset + time * 1000, epoch, serial, cycles, value }));
  }

  onsetStatistics(): OnsetStatistics | null {
    const state = this.state;
    return "graph" in state ? state.graph.onsets?.statistics() ?? null : null;
  }

  /**
   * Copy up to 1024 live post-master samples and return their sample rate.
   * When nothing is running the output is silent: `target` is cleared and the
   * sample rate is null.
   */
  readWaveform(target: Float32Array<ArrayBuffer>): number | null {
    const state = this.state;
    if (state.kind !== "active" || state.graph.ctx.state !== "running") {
      target.fill(0);
      return null;
    }
    state.graph.analyser.getFloatTimeDomainData(target);
    if (target.length > state.graph.analyser.fftSize) target.fill(0, state.graph.analyser.fftSize);
    return state.graph.ctx.sampleRate;
  }
  private state: EngineState = { kind: "idle" };

  /** Tap the same post-master signal as the speakers, only for this take. */
  captureOutput(): { stream: MediaStream; dispose(): void } {
    if (this.state.kind !== "active") throw new Error("Play the score before recording.");
    const { graph } = this.state;
    const tap = graph.ctx.createMediaStreamDestination();
    graph.node.connect(tap);
    return { stream: tap.stream, dispose: () => {
      if ("graph" in this.state && this.state.graph === graph) graph.node.disconnect(tap);
      tap.stream.getTracks().forEach(track => track.stop());
    } };
  }

  /**
   * The format sessions will run in, known before audio starts only when the
   * sample rate is configured. A session's own `format` is what its worklet reports.
   */
  readonly plannedFormat: AudioFormat | undefined;

  constructor(
    readonly samples: ProjectSamples,
    private readonly wasmUrl = "/moonbit_dsp.wasm",
    private readonly options: AudioEngineOptions = {},
  ) {
    this.plannedFormat = options.sampleRate === undefined
      ? undefined
      : { sampleRate: options.sampleRate, blockSize: DEFAULT_RENDER_QUANTUM_FRAMES };
  }

  getStatus(): AudioStatus {
    switch (this.state.kind) {
      case "idle": case "suspended": return { kind: "idle" };
      case "opening": case "resuming": return { kind: "starting" };
      case "active": return { kind: "running" };
      case "closing": return { kind: "stopping" };
      case "failed": return { kind: "error", message: this.state.message };
    }
  }

  /**
   * Open an empty session, creating or resuming a healthy graph. Call from a
   * user gesture: the context is created or resumed before this first awaits,
   * so it keeps the gesture's activation. A closing session or a cancelled
   * start gives way at once rather than making the gesture wait for it.
   */
  async openSession(
    deliver: (event: AudioEvent) => void,
    signal?: AbortSignal,
  ): Promise<OpenSessionResult> {
    const previous = this.state;
    switch (previous.kind) {
      case "active": return { kind: "busy" };
      case "opening": case "resuming": if (!previous.attempt.signal.aborted) return { kind: "busy" }; break;
      case "idle": case "suspended": case "closing": case "failed": break;
    }
    if (signal?.aborted) throw abortError();
    // One signal ends the attempt: the caller cancels, the deadline passes, or the graph fails.
    const attempt = new AbortController();
    const timer = window.setTimeout(() => attempt.abort(deadlineError()), STARTUP_DEADLINE_MS);
    const cancel = () => attempt.abort(abortError());
    signal?.addEventListener("abort", cancel, { once: true });
    try {
      const run = Symbol("audio run");
      if ((previous.kind === "suspended" || previous.kind === "closing") && previous.graph.ctx.state !== "closed") {
        return await this.resume(previous.graph, run, deliver, attempt);
      }
      if (previous.kind === "suspended" || previous.kind === "closing") void this.dispose(previous.graph);
      const opening: EngineState = { kind: "opening", run, attempt };
      this.state = opening;
      let graph: Graph | undefined;
      try {
        graph = await this.createGraph(attempt.signal);
        this.samples.connect(graph.node.port, graph.ctx.sampleRate, message => {
          const state = this.state;
          if ("graph" in state && state.graph === graph) this.fail(state, message);
        });
      } catch (error) {
        if (graph) void this.dispose(graph);
        // A later start may already have replaced this one.
        if (this.state === opening) this.state = isAbort(error) ? { kind: "idle" } : { kind: "failed", message: errorMessage(error) };
        if (isAbort(error)) throw error;
        return { kind: "failed", message: errorMessage(error) };
      }
      // These handlers follow the graph's lifetime, not a playback run.
      const ready = graph;
      ready.compiler.onmessage = ({ data }) => {
        const state = this.state;
        ready.mailbox.finish();
        if (data.kind === "problem" && state.kind === "active" && state.graph === ready && data.run === Atomics.load(ready.header, CURRENT_RUN)) {
          state.deliver({ kind: "problem", id: data.id, problem: data.problem });
        }
      };
      ready.compiler.onerror = ready.compiler.onmessageerror = () => {
        this.dispatch({ type: "error", message: "Score compiler failed" }, ready);
      };
      ready.node.port.onmessage = event => { this.dispatch(event.data, ready); };
      ready.node.onprocessorerror = () => {
        this.dispatch({ type: "error", message: "AudioWorklet processor failed" }, ready);
      };
      return this.activate(ready, run, deliver);
    } finally {
      window.clearTimeout(timer);
      signal?.removeEventListener("abort", cancel);
    }
  }

  private async resume(
    graph: Graph,
    run: symbol,
    deliver: (event: AudioEvent) => void,
    attempt: AbortController,
  ): Promise<OpenSessionResult> {
    const resuming: EngineState = { kind: "resuming", graph, run, deliver, attempt };
    this.state = resuming;
    try {
      await abortable(() => graph.ctx.resume(), attempt.signal);
      return this.activate(graph, run, deliver);
    } catch (error) {
      // Leave the engine to a later start at once; the graph closes behind it.
      const closing = this.dispose(graph);
      if (this.state === resuming) this.state = isAbort(error) ? { kind: "idle" } : { kind: "failed", message: errorMessage(error) };
      await closing;
      if (isAbort(error)) throw error;
      deliver({ kind: "failed", message: errorMessage(error) });
      return { kind: "failed", message: errorMessage(error) };
    }
  }

  private activate(graph: Graph, run: symbol, deliver: (event: AudioEvent) => void): OpenSessionResult {
    this.state = { kind: "active", run, graph, deliver };
    this.discardOnsets();
    // Sample reports before activation, or while suspended, reached no session.
    graph.node.port.postMessage({ type: "sample-report" });
    const session: AudioSession = {
      format: graph.format,
      close: () => this.close(run),
      update: (id, input) => this.command(run, { type: "compile", id: id.value, restart: false, wire: input.wire }),
      restart: (id, input) => this.command(run, { type: "compile", id: id.value, restart: true, wire: input.wire }),
      play: id => this.command(run, { type: "player-play", id: id.value }),
      pause: id => this.command(run, { type: "player-pause", id: id.value }),
    };
    return { kind: "opened", session };
  }

  private async createGraph(signal: AbortSignal): Promise<Graph> {
    signal.throwIfAborted();
    if (!globalThis.crossOriginIsolated || typeof SharedArrayBuffer === "undefined") {
      throw new Error("Live playback requires cross-origin isolation (COOP and COEP). You can still edit and save your score.");
    }
    const ctx = new AudioContext({ sampleRate: this.options.sampleRate, latencyHint: this.options.latencyHint });
    // A browser may create the context suspended until a user gesture lets it run.
    // Ask now, inside the caller's gesture; a session is reported only once audio runs.
    const running = ctx.state === "running" ? Promise.resolve() : ctx.resume();
    void running.catch(() => { /* Observed below, after the graph is built. */ });
    let node: AudioWorkletNode | undefined;
    let analyser: AnalyserNode | undefined;
    try {
      analyser = new AnalyserNode(ctx, { fftSize: 1024, smoothingTimeConstant: 0 });
      const wasmModule = await abortable(() => loadWasmModule(this.wasmUrl, signal), signal);
      const reader = await abortable(() => loadWasmModule("/score-reader.wasm", signal), signal);
      await warmUp(wasmModule, signal);
      const memory = createArena();
      const onsets = this.options.enableOnsets !== false
        ? new OnsetRing(new SharedArrayBuffer(ONSET_BYTES)) : null;
      const signals = onsets ? new SignalRing(new SharedArrayBuffer(SIGNAL_BYTES)) : null;
      await abortable(() => ctx.audioWorklet.addModule("/scheduler-processor.js"), signal);
      node = new AudioWorkletNode(ctx, "moondsp-scheduler", {
        numberOfInputs: 0, numberOfOutputs: 1, outputChannelCount: [2],
        processorOptions: { wasmModule, memory, reader, onsetBuffer: onsets?.buffer, signalBuffer: signals?.buffer },
      });
      const ready = this.waitForReady(node, signal);
      node.connect(ctx.destination);
      node.connect(analyser);
      const format = await ready;
      // The worklet copies the bank into its store a block's share at a time.
      // Recordings download and decode meanwhile; the status channel shows them loading.
      // A start that fails or is cancelled stops downloading them.
      void sendSampleBank(ctx, node.port, recordedBank(ctx.sampleRate), signal);
      await abortable(() => running, signal);
      const compiler = new Worker(new URL("./compiler-worker.ts", import.meta.url), { type: "module" });
      compiler.postMessage(memory);
      const submissions = mailbox<Submission>(item => compiler.postMessage(item));
      return { ctx, node, analyser, onsets, signals, format, compiler, mailbox: submissions, header: new Int32Array(memory.buffer) };
    } catch (error) {
      await release(ctx, node, analyser);
      throw error;
    }
  }

  /** Resolves with the format the worklet built its player for. */
  private waitForReady(node: AudioWorkletNode, signal: AbortSignal): Promise<AudioFormat> {
    signal.throwIfAborted();
    return new Promise<AudioFormat>((resolve, reject) => {
      const fail = (error: unknown) => {
        signal.removeEventListener("abort", onAbort);
        reject(error);
      };
      const onAbort = () => fail(signal.reason ?? abortError());
      signal.addEventListener("abort", onAbort, { once: true });
      node.onprocessorerror = () => fail(new Error("AudioWorklet processor failed during startup"));
      node.port.onmessage = event => {
        const message = decodeWorkletMessage(event.data);
        switch (message.kind) {
          case "ready": signal.removeEventListener("abort", onAbort); resolve(message.format); break;
          case "runtime-error": case "protocol-error": fail(new Error(message.message)); break;
          case "status": case "samples": break;
          case "sample-receipt": case "receipt": fail(new Error("Playback receipt arrived before worklet readiness")); break;
        }
      };
    });
  }


  private dispatch(raw: unknown, graph: Graph): "delivered" | "obsolete-session" {
    const state = this.state;
    if (!("graph" in state) || state.graph !== graph) return "obsolete-session";
    const message = decodeWorkletMessage(raw);
    switch (message.kind) {
      case "sample-receipt":
        return this.samples.receive(message) ? "delivered" : "obsolete-session";
      case "receipt": case "status":
        if (state.kind !== "active" || message.run !== Atomics.load(graph.header, CURRENT_RUN)) return "obsolete-session";
        state.deliver(message);
        return "delivered";
      case "samples":
        if (state.kind === "active") state.deliver(message);
        return "delivered";
      case "ready":
        this.fail(state, "Worklet announced readiness twice");
        return "delivered";
      case "protocol-error": case "runtime-error":
        this.fail(state, message.message);
        return "delivered";
    }
  }

  private fail(state: Extract<EngineState, { graph: Graph }>, message: string): void {
    if (state.kind === "resuming") {
      state.attempt.abort(new Error(message));
      return;
    }
    void this.dispose(state.graph);
    this.state = { kind: "failed", message };
    if (state.kind !== "suspended") state.deliver({ kind: "failed", message });
  }

  /** Test injection crosses the same unknown-message decoder as MessagePort. */
  _testInjectReply(raw: unknown): "delivered" | "obsolete-session" {
    return "graph" in this.state ? this.dispatch(raw, this.state.graph) : "obsolete-session";
  }

  /** One authority check for every command issued by a session capability. */
  private command(run: symbol, command: SessionCommand): SessionCommandResult {
    const state = this.state;
    if (state.kind !== "active" || state.run !== run) return "session-expired";
    if (command.type === "compile") {
      const { id, restart, wire } = command;
      if (restart) this.discardOnsets();
      const entries = Array.from(this.samples.entries.values(), ({ name, root }) => ({ name, root }));
      const request = { id, restart, wire, entries, run: Atomics.load(state.graph.header, CURRENT_RUN) };
      const previous = state.graph.mailbox.submit(request);
      if (previous) state.deliver({ kind: "superseded", id: previous.id });
    } else {
      this.onsetEpoch++;
      state.graph.node.port.postMessage({ ...command, run: Atomics.load(state.graph.header, CURRENT_RUN), onsetGeneration: this.onsetEpoch });
    }
    return "issued";
  }

  private async close(run: symbol): Promise<CloseSessionResult> {
    const active = this.state;
    if (active.kind !== "active" || active.run !== run) return { kind: "session-expired" };
    const closing = { ...active, kind: "closing" as const };
    const graph = active.graph;
    Atomics.add(graph.header, CURRENT_RUN, 1);
    graph.mailbox.stop();
    this.discardOnsets();
    this.state = closing;
    try {
      await graph.ctx.suspend();
    } catch {
      if (this.state !== closing) return { kind: "session-expired" };
      void this.dispose(graph);
      this.state = { kind: "idle" };
      return { kind: "closed" };
    }
    if (this.state !== closing) return { kind: "session-expired" };
    this.state = { kind: "suspended", graph };
    return { kind: "closed" };
  }
  shutdown(): void {
    const state = this.state;
    if (state.kind === "opening" || state.kind === "resuming") state.attempt.abort(abortError());
    else if ("graph" in state) void this.dispose(state.graph);
    this.state = { kind: "idle" };
  }
  private dispose(graph: Graph): Promise<void> {
    graph.compiler.onmessage = graph.compiler.onerror = graph.compiler.onmessageerror = null;
    graph.compiler.terminate();
    this.samples.disconnect(graph.node.port);
    return release(graph.ctx, graph.node, graph.analyser);
  }
}

/** Detaches a graph, built or partly built, and closes its context. */
async function release(ctx: AudioContext, ...nodes: (AudioNode | undefined)[]): Promise<void> {
  for (const node of nodes) {
    if (node instanceof AudioWorkletNode) { node.port.onmessage = null; node.onprocessorerror = null; }
    node?.disconnect();
  }
  if (ctx.state !== "closed") await ctx.close().catch(error => console.warn("Audio close failed", error));
}
