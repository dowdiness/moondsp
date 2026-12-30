import { loadRecording } from "../../sample-bank.js";
import type { AuditionRenderRequest, AuditionRenderResponse } from "./audition-worker";
import type { AuditionPlan } from "./sound-catalog";
import { recordedBank } from "./generated/recorded-samples.js";
import { sampleLayout, type ProjectSamples } from "./local-samples";
import type { Preview, PreviewRequest } from "./preview";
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
  resolve: (preview: Preview | null) => void;
  reject: (error: Error) => void;
}>;

/**
 * Lets a sound be heard without disturbing the playback or the user's score. A worker
 * of its own renders each preview with the program that plays the scores.
 */
export class SoundAuditioner {
  private phase: AuditionerPhase = { kind: "idle" };
  private worker: Worker | null = null;
  private module?: Promise<WebAssembly.Module>;
  private readonly pendingRenders = new Map<number, PendingRender>();
  private nextRenderId = 0;
  /** The previews of the sounds that every page has. */
  private readonly cache = new Map<string, AudioBuffer>();
  private generation = 0;

  constructor(
    private readonly wasmUrl: string,
    private readonly samples: Pick<ProjectSamples, "recording" | "entries">,
    /** The text above the score. */
    private readonly sounds: () => string,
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

  private cancelAllPending(): void {
    for (const pending of this.pendingRenders.values()) pending.resolve(null);
    this.pendingRenders.clear();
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
      if (response.ok) pending.resolve(response.preview);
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

  private async render(ctx: AudioContext, preview: PreviewRequest, sampleRate = ctx.sampleRate): Promise<AudioBuffer | null> {
    this.module ??= loadWasmModule(this.wasmUrl).catch(error => {
      this.module = undefined;
      throw error;
    });
    const wasmModule = await this.module;
    if (this.phase.kind === "disposed") return null;
    const worker = this.ensureWorker();
    const id = ++this.nextRenderId;

    const rendered = await new Promise<Preview | null>((resolve, reject) => {
      this.pendingRenders.set(id, { resolve, reject });
      const request: AuditionRenderRequest = { id, wasmModule, sampleRate, preview };
      worker.postMessage(request);
    });
    if (!rendered) return null;

    const buffer = ctx.createBuffer(2, rendered.left.length, sampleRate);
    buffer.copyToChannel(rendered.left, 0);
    buffer.copyToChannel(rendered.right, 1);
    return buffer;
  }

  private async loadBuffer(ctx: AudioContext, plan: AuditionPlan): Promise<AudioBuffer | null> {
    const { score } = plan;
    // There is no end to what an author writes or brings, so that is not kept.
    if (plan.kind === "written") return this.render(ctx, { text: `${this.sounds()}\n${score}` });
    if (plan.kind === "local") {
      const { pcm, channels, sampleRate } = this.samples.recording(plan.name);
      const { entries } = this.samples;
      const { slot } = entries.get(plan.name)!;
      return this.render(ctx, {
        text: score,
        entries: sampleLayout(entries),
        load: { type: "sample-load", slot, id: 1, channels, data: pcm },
      }, sampleRate);
    }
    const key = `${score}@${ctx.sampleRate}`;
    const cached = this.cache.get(key);
    if (cached) return cached;

    const load = plan.kind === "recorded"
      ? await loadRecording(ctx, recordedBank(ctx.sampleRate).find(({ name }) => name === plan.name)!)
      : undefined;
    const buffer = await this.render(ctx, { text: score, load });
    if (!buffer) return null;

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
    if (!buffer || this.phase !== ready || token !== this.generation) return;

    this.stopActive(ready);
    const source = ready.ctx.createBufferSource();
    source.buffer = buffer;
    // For the end, when it is stopped.
    const gain = ready.ctx.createGain();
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
    this.cancelAllPending();
    if (prev.kind === "ready") {
      this.stopActive(prev);
      if (prev.ctx.state !== "closed") {
        void prev.ctx.close().catch(() => {});
      }
    }
    this.cache.clear();
  }
}
