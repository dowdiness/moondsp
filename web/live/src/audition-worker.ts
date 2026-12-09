import { instantiateMoonBitWasm } from "../../moonbit-wasm.js";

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

export type AuditionRenderRequest = Readonly<{
  id: number;
  wasmModule: WebAssembly.Module;
  sampleRate: number;
  wire: string;
  cacheKey: string;
}>;

export type AuditionRenderResponse =
  | Readonly<{ id: number; ok: true; left: Float32Array; right: Float32Array }>
  | Readonly<{ id: number; ok: false; message: string }>;

let cachedInstance: { exports: WasmPreviewExports; sampleRate: number } | null = null;

function ensureInstance(module: WebAssembly.Module, sampleRate: number): WasmPreviewExports {
  if (cachedInstance && cachedInstance.sampleRate === sampleRate) {
    return cachedInstance.exports;
  }
  const exports = instantiateMoonBitWasm(module).exports as unknown as WasmPreviewExports;
  if (!exports.init_sample_store(sampleRate)) {
    throw new Error("Preview sample store initialization failed");
  }
  if (!exports.init_scheduler_graph(PREVIEW_BLOCK_SIZE)) {
    throw new Error("Preview scheduler graph initialization failed");
  }
  cachedInstance = { exports, sampleRate };
  return exports;
}

function renderPreview(request: AuditionRenderRequest): { left: Float32Array; right: Float32Array } {
  const wasm = ensureInstance(request.wasmModule, request.sampleRate);
  wasm.clear_playback_input();
  for (let i = 0; i < request.wire.length; i++) {
    wasm.push_playback_char(request.wire.charCodeAt(i));
  }
  if (wasm.player_restart_input() !== 0) {
    throw new Error(`Could not prepare preview for ${request.cacheKey}`);
  }
  wasm.player_play();

  const blocks = Math.max(1, Math.ceil((PREVIEW_DURATION_SECONDS * request.sampleRate) / PREVIEW_BLOCK_SIZE));
  const totalFrames = blocks * PREVIEW_BLOCK_SIZE;
  const left = new Float32Array(totalFrames);
  const right = new Float32Array(totalFrames);

  for (let b = 0; b < blocks; b++) {
    wasm.process_scheduler_block();
    const base = b * PREVIEW_BLOCK_SIZE;
    for (let i = 0; i < PREVIEW_BLOCK_SIZE; i++) {
      left[base + i] = wasm.scheduler_left_sample(i);
      right[base + i] = wasm.scheduler_right_sample(i);
    }
  }

  const fadeFrames = Math.min(totalFrames, Math.floor(PREVIEW_FADE_OUT_SECONDS * request.sampleRate));
  const fadeStart = totalFrames - fadeFrames;
  for (let i = 0; i < fadeFrames; i++) {
    const scale = (fadeFrames - i) / fadeFrames;
    left[fadeStart + i] *= scale;
    right[fadeStart + i] *= scale;
  }

  return { left, right };
}

type WorkerScope = {
  addEventListener(type: "message", listener: (event: MessageEvent<AuditionRenderRequest>) => void): void;
  postMessage(message: AuditionRenderResponse, transfer?: Transferable[]): void;
};

const workerSelf = self as unknown as WorkerScope;

workerSelf.addEventListener("message", event => {
  const request = event.data;
  try {
    const { left, right } = renderPreview(request);
    const response: AuditionRenderResponse = { id: request.id, ok: true, left, right };
    workerSelf.postMessage(response, [left.buffer, right.buffer]);
  } catch (error) {
    const response: AuditionRenderResponse = {
      id: request.id,
      ok: false,
      message: error instanceof Error ? error.message : String(error),
    };
    workerSelf.postMessage(response);
  }
});
