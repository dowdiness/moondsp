import { BLOCK_FRAMES } from "../../sound-ring.js";
import { ScoreProgram } from "./score-program";

const PREVIEW_DURATION_SECONDS = 0.85;
const PREVIEW_FADE_OUT_SECONDS = 0.02;

export type AuditionRenderRequest = Readonly<{
  id: number;
  wasmModule: WebAssembly.Module;
  sampleRate: number;
  source: string;
}>;

export type AuditionRenderResponse =
  | Readonly<{ id: number; ok: true; left: Float32Array; right: Float32Array }>
  | Readonly<{ id: number; ok: false; message: string }>;

let cached: { program: ScoreProgram; sampleRate: number } | null = null;

function programAt(module: WebAssembly.Module, sampleRate: number): ScoreProgram {
  if (cached?.sampleRate !== sampleRate) {
    cached = { program: new ScoreProgram(module, sampleRate, () => {}), sampleRate };
  }
  return cached.program;
}

function renderPreview(request: AuditionRenderRequest): { left: Float32Array; right: Float32Array } {
  const program = programAt(request.wasmModule, request.sampleRate);
  const words = program.compile(JSON.stringify({ schema: 2, text: request.source }));
  if (!(words instanceof Int32Array)) throw new Error(words.message);
  const refusal = program.take(words, "beginning");
  if (refusal) throw new Error(refusal.message);

  const blocks = Math.max(1, Math.ceil((PREVIEW_DURATION_SECONDS * request.sampleRate) / BLOCK_FRAMES));
  const totalFrames = blocks * BLOCK_FRAMES;
  const left = new Float32Array(totalFrames);
  const right = new Float32Array(totalFrames);

  for (let b = 0; b < blocks; b++) {
    program.process();
    const base = b * BLOCK_FRAMES;
    for (let i = 0; i < BLOCK_FRAMES; i++) {
      left[base + i] = program.wasm.player_left_sample(i);
      right[base + i] = program.wasm.player_right_sample(i);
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
