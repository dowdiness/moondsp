// Audio resource owner. Opening produces a capability tied to one playback run;
// score/tempo operations do not exist on a stopped engine.
import type { PlaybackInput, SourceProblem } from "./authoring";
import type { Compiled, CompilerSetup, Submission } from "./compiler-worker";
import type { EngineSetup } from "./engine-worker";
import { mailbox } from "./mailbox";
import { BLOCK_FRAMES, RingControl, announce, createRing, type SoundRing } from "../../sound-ring.js";
import type { SampleReport, SampleStatus } from "../../sample-loader.js";
import type { AudioFormat, PlayerReceipt, PlayerSnapshot, Refusal } from "./playback-protocol";
import { sendSampleBank } from "../../sample-bank.js";
import { recordedBank } from "./generated/recorded-samples.js";
import { loadWasmModule } from "./wasm-module";
import { sampleLayout, type EnginePort, type ProjectSamples } from "./local-samples";
import type { EngineReport } from "./score-engine";
import type { DocumentText } from "./score-program";
import { Transport } from "./transport";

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
  /** `misses` counts how often the sound broke off because the engine was late. */
  | { kind: "status"; snapshot: PlayerSnapshot; misses: number }
  | { kind: "samples"; samples: SampleStatus }
  | { kind: "failed"; message: string };
export type CloseSessionResult = { kind: "closed" } | { kind: "session-expired" };
export type SessionCommandResult = "issued" | "session-expired";

export type { AudioFormat };

export type AudioSession = Readonly<{
  /** The format this session's audio runs in. */
  format: AudioFormat;
  close(): Promise<CloseSessionResult>;
  update(id: number, input: PlaybackInput): SessionCommandResult;
  restart(id: number, input: PlaybackInput): SessionCommandResult;
  play(id: number): SessionCommandResult;
  pause(id: number): SessionCommandResult;
}>;
export type OpenSessionResult =
  | { kind: "opened"; session: AudioSession }
  | { kind: "failed"; message: string }
  | { kind: "busy" };

export type OnsetObservation = Readonly<{ fields: readonly number[]; at: number }>;
/** The value a sounding note follows from one authored signal, at listener time `at` (ms). */
export type SignalObservation = Readonly<{ at: number; epoch: number; serial: number; cycles: number; value: number }>;

type EngineMessage = EngineReport | SampleReport | Readonly<{ type: "ready" }>;

type Graph = Readonly<{
  compiler: Worker;
  engine: Worker;
  /** Sends to the engine, which does not look for messages all the time. */
  port: EnginePort;
  mailbox: ReturnType<typeof mailbox<Text>>;
  transport: Transport;
  control: RingControl;
  ctx: AudioContext;
  node: AudioWorkletNode;
  analyser: AnalyserNode;
}>;
type GraphRun = Readonly<{
  run: symbol;
  graph: Graph;
  deliver: (event: AudioEvent) => void;
}>;
type Text = Pick<Submission, "id" | "text" | "entries">;
type SessionCommand =
  | Readonly<{ type: "update" | "restart"; id: number; text: DocumentText }>
  | Readonly<{ type: "play" | "pause"; id: number }>;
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
  /** Observed device-time mapping, not a second musical clock. Main thread only. */
  readOnsets(now: number): readonly OnsetObservation[] {
    return this.observed("onsets", now, (fields, at) => ({ fields, at }));
  }

  /** The values of signals that sounded since the last call, at listener time. Main thread only. */
  readSignals(now: number): readonly SignalObservation[] {
    return this.observed("signals", now, ([, epoch, serial, cycles, value], at) => ({ at, epoch, serial, cycles, value }));
  }

  private observed<T>(kind: "onsets" | "signals", now: number, observation: (fields: number[], at: number) => T): T[] {
    const state = this.state;
    if (state.kind !== "active" || state.graph.ctx.state !== "running") return [];
    const { ctx, transport } = state.graph;
    const rows = transport.take(kind, Math.round(ctx.currentTime * ctx.sampleRate));
    if (!rows.length) return [];
    const offset = listenerOffset(ctx, now);
    return rows.map(([frame, ...rest]) => {
      const seconds = frame / ctx.sampleRate;
      return observation([seconds, ...rest], offset + seconds * 1000);
    });
  }

  /** How often the sound broke off, and how far the engine is ahead, or null without a graph. */
  statistics(): ReturnType<RingControl["statistics"]> | null {
    return "graph" in this.state ? this.state.graph.control.statistics() : null;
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
   * sample rate is configured.
   */
  readonly plannedFormat: AudioFormat | undefined;

  constructor(
    readonly samples: ProjectSamples,
    private readonly wasmUrl = "/moonbit_dsp.wasm",
    private readonly options: AudioEngineOptions = {},
  ) {
    this.plannedFormat = options.sampleRate === undefined
      ? undefined
      : { sampleRate: options.sampleRate, blockSize: BLOCK_FRAMES };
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
        this.samples.connect(graph.port, graph.ctx.sampleRate, message => {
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
      ready.compiler.onmessage = ({ data }: MessageEvent<Compiled>) => this.compiled(data, ready);
      ready.engine.onmessage = ({ data }: MessageEvent<EngineMessage>) => this.dispatch(data, ready);
      const fails = (message: string) => () => this.dispatch({ type: "error", message }, ready);
      ready.compiler.onerror = ready.compiler.onmessageerror = fails("Score compiler failed");
      ready.engine.onerror = ready.engine.onmessageerror = fails("Audio engine failed");
      ready.node.onprocessorerror = fails("Audio output failed");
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
    // Sample reports before activation, or while suspended, reached no session.
    graph.port.postMessage({ type: "sample-report" });
    const session: AudioSession = {
      format: { sampleRate: graph.ctx.sampleRate, blockSize: BLOCK_FRAMES },
      close: () => this.close(run),
      update: (id, { text, identities }) => this.command(run, { type: "update", id, text: { text, identities } }),
      restart: (id, { text, identities }) => this.command(run, { type: "restart", id, text: { text, identities } }),
      play: id => this.command(run, { type: "play", id }),
      pause: id => this.command(run, { type: "pause", id }),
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
    let engine: Worker | undefined;
    let compiler: Worker | undefined;
    try {
      analyser = new AnalyserNode(ctx, { fftSize: 1024, smoothingTimeConstant: 0 });
      const module = await abortable(() => loadWasmModule(this.wasmUrl, signal), signal);
      const { sampleRate } = ctx;
      const ring = createRing(sampleRate);
      const scores = new MessageChannel();
      engine = new Worker(new URL("./engine-worker.ts", import.meta.url), { type: "module" });
      const ready = this.waitForReady(engine, signal);
      const observes = this.options.enableOnsets !== false;
      engine.postMessage({ module, sampleRate, ring, compiler: scores.port1, observes } satisfies EngineSetup, [scores.port1]);
      compiler = new Worker(new URL("./compiler-worker.ts", import.meta.url), { type: "module" });
      compiler.postMessage({ module, sampleRate, ring, engine: scores.port2 } satisfies CompilerSetup, [scores.port2]);
      await abortable(() => Promise.all([ready, ctx.audioWorklet.addModule("/sound-ring-processor.js")]), signal);
      node = new AudioWorkletNode(ctx, "moondsp-sound-ring", {
        numberOfInputs: 0, numberOfOutputs: 1, outputChannelCount: [2], processorOptions: { ring },
      });
      node.connect(ctx.destination);
      node.connect(analyser);
      const graph = this.assemble({ ctx, node, analyser, engine, compiler }, ring);
      // The engine copies the bank into its store piece by piece. Recordings
      // download and decode meanwhile; the status channel shows them loading.
      // A start that fails or is cancelled stops downloading them.
      void sendSampleBank(ctx, graph.port, recordedBank(sampleRate), signal);
      await abortable(() => running, signal);
      return graph;
    } catch (error) {
      await release({ ctx, node, analyser, engine, compiler });
      throw error;
    }
  }

  private assemble(parts: Pick<Graph, "ctx" | "node" | "analyser" | "engine" | "compiler">, ring: SoundRing): Graph {
    const { ctx, engine, compiler } = parts;
    const control = new RingControl(ring);
    const transport = new Transport(control, ctx.sampleRate, snapshot => {
      const { state } = this;
      if (state.kind === "active" && state.graph === graph) {
        state.deliver({ kind: "status", snapshot, misses: control.statistics().misses });
      }
    });
    const graph: Graph = {
      ...parts,
      control,
      transport,
      mailbox: mailbox<Text>(text => submit(compiler, transport, text)),
      port: { postMessage: (message, transfer = []) => {
        engine.postMessage(message, transfer);
        announce(ring);
      } },
    };
    return graph;
  }

  /** Resolves when the engine can take messages. */
  private waitForReady(engine: Worker, signal: AbortSignal): Promise<void> {
    signal.throwIfAborted();
    return new Promise<void>((resolve, reject) => {
      const lifetime = new AbortController();
      const settle = (settled: () => void) => () => { lifetime.abort(); settled(); };
      signal.addEventListener("abort", settle(() => reject(signal.reason ?? abortError())), { signal: lifetime.signal });
      engine.addEventListener("error", settle(() => reject(new Error("Audio engine failed to start"))), { signal: lifetime.signal });
      engine.addEventListener("message", settle(resolve), { signal: lifetime.signal });
    });
  }

  /** The compiler has read a text. If that can be played, the engine answers for it. */
  private compiled({ id, refusal }: Compiled, graph: Graph): void {
    graph.mailbox.finish();
    if (!refusal) return;
    const { state } = this;
    graph.transport.refused(id);
    if (state.kind !== "active" || state.graph !== graph) return;
    if (isRefusal(refusal)) state.deliver(receipt(id, refusal));
    else state.deliver({ kind: "problem", id, problem: refusal });
  }

  private dispatch(message: EngineMessage, graph: Graph): "delivered" | "obsolete-session" {
    const state = this.state;
    if (!("graph" in state) || state.graph !== graph) return "obsolete-session";
    switch (message.type) {
      case "sample-receipt":
        return this.samples.receive(message) ? "delivered" : "obsolete-session";
      case "status": graph.transport.status(message); break;
      case "observations": graph.transport.observed(message); break;
      case "answer":
        if (message.refusal) graph.transport.refused(message.id);
        if (state.kind !== "active") return "obsolete-session";
        state.deliver(receipt(message.id, message.refusal));
        break;
      case "sample-status":
        if (state.kind === "active") state.deliver({ kind: "samples", samples: message });
        break;
      case "ready": break;
      case "error": this.fail(state, message.message); break;
    }
    return "delivered";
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

  /** Lets a test report what the engine does not do by itself. */
  _testInjectReply(message: EngineMessage): "delivered" | "obsolete-session" {
    return "graph" in this.state ? this.dispatch(message, this.state.graph) : "obsolete-session";
  }

  /** One authority check for every command issued by a session capability. */
  private command(run: symbol, command: SessionCommand): SessionCommandResult {
    const state = this.state;
    if (state.kind !== "active" || state.run !== run) return "session-expired";
    const { graph: { transport, mailbox, compiler, port }, deliver } = state;
    const { id } = command;
    const entries = sampleLayout(this.samples.entries);
    // The text that is sent next begins it.
    if (command.type === "restart") transport.start();
    switch (command.type) {
      case "restart": case "update": {
        const previous = mailbox.submit({ id, text: command.text, entries });
        if (previous) deliver({ kind: "superseded", id: previous.id });
        break;
      }
      case "play": {
        const answer = transport.play(id);
        if (typeof answer === "number") {
          // Not through the mailbox: a text that waits there is played after it.
          compiler.postMessage({ id, run: answer, text: null, entries } satisfies Submission);
          break;
        }
        // It may be asleep.
        port.postMessage({ type: "wake" });
        deliver(receipt(id, answer === "goes-on" ? null : NOTHING_PLAYS));
        break;
      }
      case "pause":
        deliver(receipt(id, transport.pause() === "paused" ? null : NOTHING_PLAYS));
        break;
    }
    return "issued";
  }

  private async close(run: symbol): Promise<CloseSessionResult> {
    const active = this.state;
    if (active.kind !== "active" || active.run !== run) return { kind: "session-expired" };
    const closing = { ...active, kind: "closing" as const };
    const graph = active.graph;
    graph.transport.stop();
    graph.mailbox.stop();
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
    graph.transport.stop();
    this.samples.disconnect(graph.port);
    return release(graph);
  }
}

function submit(compiler: Worker, transport: Transport, text: Text): void {
  compiler.postMessage({ ...text, run: transport.runFor(text.id) } satisfies Submission);
}

const NOTHING_PLAYS: Refusal = { kind: "rejected", message: "Nothing plays yet" };

function isRefusal(refusal: SourceProblem | Refusal): refusal is Refusal {
  return refusal.kind === "rejected" || refusal.kind === "restart-required";
}

function receipt(id: number, refusal: Refusal | null): AudioEvent {
  return { kind: "receipt", receipt: { id, ...(refusal ?? { kind: "accepted" }) } };
}

/** Ends the workers, detaches the nodes and closes the context of a graph, built or partly built. */
async function release({ ctx, node, analyser, engine, compiler }: Pick<Graph, "ctx"> & Partial<Graph>): Promise<void> {
  for (const worker of [engine, compiler]) {
    if (!worker) continue;
    worker.onmessage = worker.onerror = worker.onmessageerror = null;
    worker.terminate();
  }
  if (node) node.onprocessorerror = null;
  node?.disconnect();
  analyser?.disconnect();
  if (ctx.state !== "closed") await ctx.close().catch(error => console.warn("Audio close failed", error));
}
