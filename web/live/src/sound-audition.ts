import type { Draft } from "./authoring";
import { decodeRecordedSample } from "../../sample-bank.js";
import type { AuditionPlan } from "./sound-catalog";

const PREVIEW_BLOCK_SIZE = 128;
const PREVIEW_DURATION_SECONDS = 0.85;
const PREVIEW_FADE_OUT_SECONDS = 0.02;

type WasmPreviewExports = {
  init_sample_store(sampleRate: number): boolean;
  init_scheduler_graph(blockSize: number): boolean;
  clear_playback_input(): void;
  push_playback_char(code: number): void;
  player_restart_input(): number;
  player_play(): number;
  process_scheduler_block(): boolean;
  scheduler_left_sample(index: number): number;
  scheduler_right_sample(index: number): number;
};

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

/**
 * Executes pre-parsed `AuditionPlan`s on demand without disturbing the main
 * playback engine or the user's score.
 */
export class SoundAuditioner {
  private phase: AuditionerPhase = { kind: "idle" };
  private wasmModule: Promise<WebAssembly.Module> | null = null;
  private wasmInstance: { exports: WasmPreviewExports; sampleRate: number } | null = null;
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
        if (this.phase.ctx.state !== "closed") return this.phase;
        this.phase = { kind: "ready", ctx: new AudioContext(), active: null };
        return this.phase;
      case "idle":
        this.phase = { kind: "ready", ctx: new AudioContext(), active: null };
        return this.phase;
    }
  }

  private async ensureWasm(sampleRate: number): Promise<WasmPreviewExports> {
    if (this.wasmInstance && this.wasmInstance.sampleRate === sampleRate) {
      return this.wasmInstance.exports;
    }
    if (!this.wasmModule) {
      this.wasmModule = fetch(this.wasmUrl)
        .then(res => {
          if (!res.ok) throw new Error(`Failed to fetch ${this.wasmUrl}: ${res.status}`);
          return res.arrayBuffer();
        })
        .then(bytes => WebAssembly.compile(bytes));
    }
    const module = await this.wasmModule;
    const instance = new WebAssembly.Instance(module, {
      spectest: { print_char() {} },
      "moonbit:ffi": {
        make_closure(funcref: (...args: unknown[]) => unknown, closure: unknown) {
          return funcref.bind(null, closure);
        },
      },
    });
    const exports = instance.exports as unknown as WasmPreviewExports;
    if (!exports.init_sample_store(sampleRate)) {
      throw new Error("Preview sample store initialization failed");
    }
    if (!exports.init_scheduler_graph(PREVIEW_BLOCK_SIZE)) {
      throw new Error("Preview scheduler graph initialization failed");
    }
    this.wasmInstance = { exports, sampleRate };
    return exports;
  }

  private async loadBuffer(ctx: AudioContext, plan: AuditionPlan): Promise<AudioBuffer> {
    const key = `${plan.cacheKey}@${ctx.sampleRate}`;
    const cached = this.cache.get(key);
    if (cached) return cached;

    let buffer: AudioBuffer;
    switch (plan.kind) {
      case "recorded":
        buffer = await decodeRecordedSample(ctx, plan.name);
        break;
      case "synthesized": {
        const wasm = await this.ensureWasm(ctx.sampleRate);
        const wire = this.createDraft(plan.score).prepare().wire;
        wasm.clear_playback_input();
        for (let i = 0; i < wire.length; i++) wasm.push_playback_char(wire.charCodeAt(i));
        if (wasm.player_restart_input() !== 0) {
          throw new Error(`Could not prepare preview for ${plan.cacheKey}`);
        }
        wasm.player_play();

        const blocks = Math.max(1, Math.ceil((PREVIEW_DURATION_SECONDS * ctx.sampleRate) / PREVIEW_BLOCK_SIZE));
        const totalFrames = blocks * PREVIEW_BLOCK_SIZE;
        buffer = ctx.createBuffer(2, totalFrames, ctx.sampleRate);
        const left = buffer.getChannelData(0);
        const right = buffer.getChannelData(1);

        for (let b = 0; b < blocks; b++) {
          wasm.process_scheduler_block();
          const base = b * PREVIEW_BLOCK_SIZE;
          for (let i = 0; i < PREVIEW_BLOCK_SIZE; i++) {
            left[base + i] = wasm.scheduler_left_sample(i);
            right[base + i] = wasm.scheduler_right_sample(i);
          }
        }

        const fadeFrames = Math.min(totalFrames, Math.floor(PREVIEW_FADE_OUT_SECONDS * ctx.sampleRate));
        const fadeStart = totalFrames - fadeFrames;
        for (let i = 0; i < fadeFrames; i++) {
          const scale = (fadeFrames - i) / fadeFrames;
          left[fadeStart + i] *= scale;
          right[fadeStart + i] *= scale;
        }
        break;
      }
    }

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
    if (prev.kind === "ready") {
      this.stopActive(prev);
      if (prev.ctx.state !== "closed") {
        void prev.ctx.close().catch(() => {});
      }
    }
    this.cache.clear();
    this.wasmInstance = null;
  }
}
