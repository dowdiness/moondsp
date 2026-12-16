import { instantiateMoonBitWasm } from "../../moonbit-wasm.js";

const PREVIEW_BLOCK_SIZE = 128;
const PREVIEW_DURATION_SECONDS = 0.85;
const PREVIEW_FADE_OUT_SECONDS = 0.02;

type WasmPreviewExports = {
  sample_store_init(sampleRate: number): boolean;
  player_init(blockSize: number): boolean;
  player_clear_input(): void;
  player_push_char(code: number): void;
  player_restart_input(): boolean;
  player_play(): boolean;
  player_process(): boolean;
  player_left_sample(index: number): number;
  player_right_sample(index: number): number;
};

export type AuditionRenderRequest = Readonly<{
  id: number;
  wasmModule: WebAssembly.Module;
  sampleRate: number;
  wire: string;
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
  if (!exports.sample_store_init(sampleRate)) {
    throw new Error("Preview sample store initialization failed");
  }
  if (!exports.player_init(PREVIEW_BLOCK_SIZE)) {
    throw new Error("Preview scheduler graph initialization failed");
  }
  cachedInstance = { exports, sampleRate };
  return exports;
}

function renderPreview(request: AuditionRenderRequest): { left: Float32Array; right: Float32Array } {
  const wasm = ensureInstance(request.wasmModule, request.sampleRate);
  wasm.player_clear_input();
  for (let i = 0; i < request.wire.length; i++) {
    wasm.player_push_char(request.wire.charCodeAt(i));
  }
  if (!wasm.player_restart_input()) {
    throw new Error("Could not prepare preview");
  }
  wasm.player_play();

  const blocks = Math.max(1, Math.ceil((PREVIEW_DURATION_SECONDS * request.sampleRate) / PREVIEW_BLOCK_SIZE));
  const totalFrames = blocks * PREVIEW_BLOCK_SIZE;
  const left = new Float32Array(totalFrames);
  const right = new Float32Array(totalFrames);

  for (let b = 0; b < blocks; b++) {
    wasm.player_process();
    const base = b * PREVIEW_BLOCK_SIZE;
    for (let i = 0; i < PREVIEW_BLOCK_SIZE; i++) {
      left[base + i] = wasm.player_left_sample(i);
      right[base + i] = wasm.player_right_sample(i);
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
