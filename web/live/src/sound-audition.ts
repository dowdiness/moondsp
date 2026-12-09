import type { Draft } from "./authoring";
import { decodeRecordedSample, hasRecordedSample } from "../../sample-bank.js";

export type SoundCategory = "instrument" | "sample" | "drum";

export type AuditionSound = Readonly<{
  name: string;
  category: SoundCategory;
}>;

const PREVIEW_BLOCK_SIZE = 128;
const PREVIEW_DURATION_SECONDS = 0.85;
const PREVIEW_FADE_OUT_SECONDS = 0.02;

const INSTRUMENT_PREVIEW: Readonly<Record<string, Readonly<{ pitch: string; gate: number }>>> = {
  bass: { pitch: "C2", gate: 0.45 },
  pad: { pitch: "C4", gate: 0.55 },
};
const DEFAULT_INSTRUMENT_PREVIEW = { pitch: "C4", gate: 0.45 } as const;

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

/** Build a short, single-event score that showcases `sound` at a musical pitch. */
export function previewScoreFor(sound: AuditionSound): string {
  if (sound.category !== "instrument") {
    return `bpm(120); s("${sound.name}")`;
  }
  const { pitch, gate } = INSTRUMENT_PREVIEW[sound.name] ?? DEFAULT_INSTRUMENT_PREVIEW;
  return `bpm(120); note("${pitch}").s("${sound.name}").gate(${gate})`;
}

/**
 * Auditions built-in synth voices, drums, and samples on demand without
 * disturbing the main playback engine or the user's score.
 *
 * Recorded VCSL samples are decoded via the shared `sample-bank` catalog; all
 * built-in voices, drums, and procedural samples are rendered offline through
 * the moondsp Wasm engine and cached as `AudioBuffer`s.
 */
export class SoundAuditioner {
  private ctx: AudioContext | null = null;
  private wasmModule: Promise<WebAssembly.Module> | null = null;
  private wasmInstance: { exports: WasmPreviewExports; sampleRate: number } | null = null;
  private readonly cache = new Map<string, AudioBuffer>();
  private activeSource: AudioBufferSourceNode | null = null;
  private activeGain: GainNode | null = null;
  private activeOnEnded: (() => void) | null = null;
  private generation = 0;
  private disposed = false;

  constructor(
    private readonly wasmUrl: string,
    private readonly createDraft: (text: string) => Draft,
  ) {}

  private ensureContext(): AudioContext {
    if (!this.ctx || this.ctx.state === "closed") {
      this.ctx = new AudioContext();
    }
    return this.ctx;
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

  private async loadBuffer(ctx: AudioContext, sound: AuditionSound): Promise<AudioBuffer> {
    const key = `${sound.category}:${sound.name}@${ctx.sampleRate}`;
    const cached = this.cache.get(key);
    if (cached) return cached;

    let buffer: AudioBuffer;
    if (sound.category === "sample" && hasRecordedSample(sound.name)) {
      buffer = await decodeRecordedSample(ctx, sound.name);
    } else {
      const wasm = await this.ensureWasm(ctx.sampleRate);
      const wire = this.createDraft(previewScoreFor(sound)).prepare().wire;
      wasm.clear_playback_input();
      for (let i = 0; i < wire.length; i++) wasm.push_playback_char(wire.charCodeAt(i));
      if (wasm.player_restart_input() !== 0) {
        throw new Error(`Could not prepare preview for ${sound.name}`);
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
    }

    this.cache.set(key, buffer);
    return buffer;
  }

  private stopActive(): void {
    const source = this.activeSource;
    const gain = this.activeGain;
    const onEnded = this.activeOnEnded;
    this.activeSource = null;
    this.activeGain = null;
    this.activeOnEnded = null;
    onEnded?.();
    if (!source || !gain || !this.ctx) return;
    try {
      const now = this.ctx.currentTime;
      gain.gain.cancelScheduledValues(now);
      gain.gain.setValueAtTime(gain.gain.value, now);
      gain.gain.linearRampToValueAtTime(0, now + 0.015);
      source.stop(now + 0.02);
    } catch {
      // Ignore already-stopped source nodes.
    }
  }

  stop(): void {
    this.generation++;
    this.stopActive();
  }

  async audition(sound: AuditionSound, onEnded?: () => void): Promise<void> {
    if (this.disposed) return;
    const token = ++this.generation;
    const ctx = this.ensureContext();
    if (ctx.state === "suspended") await ctx.resume();
    const buffer = await this.loadBuffer(ctx, sound);
    if (this.disposed || token !== this.generation) return;

    this.stopActive();
    const source = ctx.createBufferSource();
    source.buffer = buffer;
    const gain = ctx.createGain();
    gain.gain.value = 0.85;
    source.connect(gain);
    gain.connect(ctx.destination);
    this.activeSource = source;
    this.activeGain = gain;
    this.activeOnEnded = onEnded ?? null;
    source.onended = () => {
      if (this.activeSource === source) {
        const finish = this.activeOnEnded;
        this.activeSource = null;
        this.activeGain = null;
        this.activeOnEnded = null;
        finish?.();
      }
      source.disconnect();
      gain.disconnect();
    };
    source.start();
  }

  dispose(): void {
    this.disposed = true;
    this.stop();
    this.cache.clear();
    if (this.ctx && this.ctx.state !== "closed") {
      void this.ctx.close().catch(() => {});
    }
    this.ctx = null;
    this.wasmInstance = null;
  }
}
