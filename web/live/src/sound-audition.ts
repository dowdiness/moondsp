import { decodeRecordedSample } from "../../sample-bank.js";
import type { AuditionRenderRequest, AuditionRenderResponse } from "./audition-worker";
import type { AuditionPlan } from "./sound-catalog";
import type { PreparedRecording } from "./recording-worker";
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

type StereoSamples = Readonly<{ left: Float32Array; right: Float32Array }>;

type PendingRender = Readonly<{
  resolve: (stereo: StereoSamples | null) => void;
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
  private module?: Promise<WebAssembly.Module>;
  private readonly pendingRenders = new Map<number, PendingRender>();
  private nextRenderId = 0;
  /** The previews of the sounds that every page has. */
  private readonly cache = new Map<string, AudioBuffer>();
  private generation = 0;

  constructor(
    private readonly wasmUrl: string,
    private readonly local: (name: string) => PreparedRecording,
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

  private async renderScore(
    ctx: AudioContext,
    score: string,
    sounds: string,
  ): Promise<AudioBuffer | null> {
    this.module ??= loadWasmModule(this.wasmUrl).catch(error => {
      this.module = undefined;
      throw error;
    });
    const wasmModule = await this.module;
    if (this.phase.kind === "disposed") return null;
    const worker = this.ensureWorker();
    const id = ++this.nextRenderId;

    const stereo = await new Promise<StereoSamples | null>((resolve, reject) => {
      this.pendingRenders.set(id, { resolve, reject });
      const request: AuditionRenderRequest = {
        id,
        wasmModule,
        sampleRate: ctx.sampleRate,
        text: { wire: JSON.stringify({ schema: 2, text: score }), sounds },
      };
      worker.postMessage(request);
    });
    if (!stereo) return null;

    const buffer = ctx.createBuffer(2, stereo.left.length, ctx.sampleRate);
    buffer.getChannelData(0).set(stereo.left);
    buffer.getChannelData(1).set(stereo.right);
    return buffer;
  }

  private async loadBuffer(ctx: AudioContext, plan: AuditionPlan): Promise<AudioBuffer | null> {
    if (plan.kind === "local") {
      const { pcm, channels, sampleRate } = this.local(plan.name);
      const buffer = ctx.createBuffer(channels, pcm.length / channels, sampleRate);
      for (let c = 0; c < channels; c++) {
        const lane = buffer.getChannelData(c);
        for (let i = 0; i < lane.length; i++) lane[i] = pcm[i * channels + c];
      }
      return buffer;
    }
    // There is no end to what an author writes, so that is not kept.
    if (plan.kind === "written") return this.renderScore(ctx, plan.score, this.sounds());
    const key = `${plan.kind === "recorded" ? plan.name : plan.score}@${ctx.sampleRate}`;
    const cached = this.cache.get(key);
    if (cached) return cached;

    const buffer = plan.kind === "recorded"
      ? await decodeRecordedSample(ctx, plan.name)
      : await this.renderScore(ctx, plan.score, "");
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
