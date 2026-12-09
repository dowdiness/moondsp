import type { Draft } from "./authoring";
import { decodeRecordedSample } from "../../sample-bank.js";
import type { AuditionRenderRequest, AuditionRenderResponse } from "./audition-worker";
import type { AuditionPlan } from "./sound-catalog";
import { loadWasmModule } from "./wasm-module";

type ActivePlayback = Readonly<{
  source: AudioBufferSourceNode;
  gain: GainNode;
  onEnded: () => void;
}>;

type ReadyState = {
  kind: "ready";
  ctx: AudioContext;
  active: ActivePlayback | null;
};

type AuditionerPhase =
  | { kind: "idle" }
  | ReadyState
  | { kind: "disposed" };

type PendingRender = Readonly<{
  resolve: (stereo: { left: Float32Array; right: Float32Array }) => void;
  reject: (error: Error) => void;
}>;

/**
 * Executes pre-parsed `AuditionPlan`s on demand without disturbing the main
 * playback engine or the user's score. Synthesized previews render in a
 * dedicated worker using the shared compiled `WebAssembly.Module`.
 */
export class SoundAuditioner {
  private phase: AuditionerPhase = { kind: "idle" };
  private worker: Worker | null = null;
  private readonly pendingRenders = new Map<number, PendingRender>();
  private nextRenderId = 0;
  private readonly cache = new Map<string, AudioBuffer>();
  private generation = 0;

  constructor(
    private readonly wasmUrl: string,
    private readonly createDraft: (text: string) => Draft,
  ) {}

  private ensureReady(): ReadyState | null {
    switch (this.phase.kind) {
      case "disposed":
        return null;
      case "ready":
        return this.phase;
      case "idle":
        this.phase = { kind: "ready", ctx: new AudioContext(), active: null };
        return this.phase;
    }
  }

  private rejectAllPending(error: Error): void {
    for (const pending of this.pendingRenders.values()) pending.reject(error);
    this.pendingRenders.clear();
  }

  private ensureWorker(): Worker {
    if (this.worker) return this.worker;
    const worker = new Worker(new URL("./audition-worker.ts", import.meta.url), { type: "module" });
    worker.addEventListener("message", (event: MessageEvent<AuditionRenderResponse>) => {
      const response = event.data;
      const pending = this.pendingRenders.get(response.id);
      if (!pending) return;
      this.pendingRenders.delete(response.id);
      if (response.ok) pending.resolve({ left: response.left, right: response.right });
      else pending.reject(new Error(response.message));
    });
    worker.addEventListener("error", event => {
      if (this.worker === worker) this.worker = null;
      worker.terminate();
      this.rejectAllPending(new Error(event.message || "Preview worker failed"));
    });
    this.worker = worker;
    return worker;
  }

  private async renderSynthesized(
    ctx: AudioContext,
    plan: Extract<AuditionPlan, { kind: "synthesized" }>,
  ): Promise<AudioBuffer> {
    const wasmModule = await loadWasmModule(this.wasmUrl);
    if (this.phase.kind === "disposed") throw new Error("Auditioner disposed");
    const wire = this.createDraft(plan.score).prepare().wire;
    const worker = this.ensureWorker();
    const id = ++this.nextRenderId;

    const { left, right } = await new Promise<{ left: Float32Array; right: Float32Array }>((resolve, reject) => {
      this.pendingRenders.set(id, { resolve, reject });
      const request: AuditionRenderRequest = {
        id,
        wasmModule,
        sampleRate: ctx.sampleRate,
        wire,
        cacheKey: plan.cacheKey,
      };
      worker.postMessage(request);
    });

    const buffer = ctx.createBuffer(2, left.length, ctx.sampleRate);
    buffer.getChannelData(0).set(left);
    buffer.getChannelData(1).set(right);
    return buffer;
  }

  private async loadBuffer(ctx: AudioContext, plan: AuditionPlan): Promise<AudioBuffer> {
    const key = `${plan.cacheKey}@${ctx.sampleRate}`;
    const cached = this.cache.get(key);
    if (cached) return cached;

    const buffer = plan.kind === "recorded"
      ? await decodeRecordedSample(ctx, plan.name)
      : await this.renderSynthesized(ctx, plan);

    this.cache.set(key, buffer);
    return buffer;
  }

  private stopActive(ready: ReadyState): void {
    const active = ready.active;
    if (!active) return;
    ready.active = null;
    active.onEnded();
    try {
      const now = ready.ctx.currentTime;
      active.gain.gain.cancelScheduledValues(now);
      active.gain.gain.setValueAtTime(active.gain.gain.value, now);
      active.gain.gain.linearRampToValueAtTime(0, now + 0.015);
      active.source.stop(now + 0.02);
    } catch {
      // Ignore already-stopped source nodes.
    }
  }

  stop(): void {
    this.generation++;
    if (this.phase.kind === "ready") {
      this.stopActive(this.phase);
    }
  }

  async audition(plan: AuditionPlan, onEnded: () => void): Promise<void> {
    const ready = this.ensureReady();
    if (!ready) return;
    const token = ++this.generation;
    if (ready.ctx.state === "suspended") await ready.ctx.resume();
    const buffer = await this.loadBuffer(ready.ctx, plan);
    if (this.phase !== ready || token !== this.generation) return;

    this.stopActive(ready);
    const source = ready.ctx.createBufferSource();
    source.buffer = buffer;
    const gain = ready.ctx.createGain();
    gain.gain.value = 0.85;
    source.connect(gain);
    gain.connect(ready.ctx.destination);
    const active: ActivePlayback = { source, gain, onEnded };
    ready.active = active;
    source.onended = () => {
      if (ready.active === active) {
        ready.active = null;
        active.onEnded();
      }
      source.disconnect();
      gain.disconnect();
    };
    source.start();
  }

  dispose(): void {
    if (this.phase.kind === "disposed") return;
    const prev = this.phase;
    this.generation++;
    this.phase = { kind: "disposed" };
    if (this.worker) {
      this.worker.terminate();
      this.worker = null;
    }
    this.rejectAllPending(new Error("Auditioner disposed"));
    if (prev.kind === "ready") {
      this.stopActive(prev);
      if (prev.ctx.state !== "closed") {
        void prev.ctx.close().catch(() => {});
      }
    }
    this.cache.clear();
  }
}
