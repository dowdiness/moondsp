import { instantiateMoonBitWasm } from "../../moonbit-wasm.js";
import { connectScores, createArena, scoreCompiler } from "../../score-arena.js";
import * as compiler from "./generated/authoring.js";

const PREVIEW_BLOCK_SIZE = 128;
const PREVIEW_DURATION_SECONDS = 0.85;
const PREVIEW_FADE_OUT_SECONDS = 0.02;

type WasmPreviewExports = WebAssembly.Exports & {
  init_sample_store(sampleRate: number): boolean;
  init_scheduler_graph(blockSize: number): boolean;
  process_scheduler_block(): boolean;
  scheduler_left_sample(index: number): number;
  scheduler_right_sample(index: number): number;
};

export type AuditionRenderRequest = Readonly<{
  id: number;
  wasmModule: WebAssembly.Module;
  reader: WebAssembly.Module;
  sampleRate: number;
  source: string;
}>;

export type AuditionRenderResponse =
  | Readonly<{ id: number; ok: true; left: Float32Array; right: Float32Array }>
  | Readonly<{ id: number; ok: false; message: string }>;

let cachedInstance: { exports: WasmPreviewExports; scores: ReturnType<typeof scoreCompiler>; reader: ReturnType<typeof connectScores>; sampleRate: number } | null = null;

function ensureInstance(module: WebAssembly.Module, sampleRate: number, helper: WebAssembly.Module) {
  if (cachedInstance && cachedInstance.sampleRate === sampleRate) {
    return cachedInstance;
  }
  const exports = instantiateMoonBitWasm(module).exports as unknown as WasmPreviewExports;
  if (!exports.init_sample_store(sampleRate)) {
    throw new Error("Preview sample store initialization failed");
  }
  if (!exports.init_scheduler_graph(PREVIEW_BLOCK_SIZE)) {
    throw new Error("Preview scheduler graph initialization failed");
  }
  const memory = createArena();
  const reader = connectScores(memory, helper, exports, sampleRate, PREVIEW_BLOCK_SIZE);
  cachedInstance = { exports, sampleRate, reader, scores: scoreCompiler(memory, compiler) };
  return cachedInstance;
}

function renderPreview(request: AuditionRenderRequest): { left: Float32Array; right: Float32Array } {
  const { exports: wasm, scores, reader } = ensureInstance(request.wasmModule, request.sampleRate, request.reader);
  const problem = scores.publish(request.id, 0, true, JSON.stringify({ schema: 2, text: request.source }));
  if (problem) throw Error(problem.message);
  if (!reader.boundary() || scores.decision() !== "accepted") throw Error("Could not start preview");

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
