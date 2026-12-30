import { Previewer, type Preview, type PreviewRequest } from "./preview";

export type AuditionRenderRequest = Readonly<{
  id: number;
  wasmModule: WebAssembly.Module;
  sampleRate: number;
  preview: PreviewRequest;
}>;

export type AuditionRenderResponse =
  | Readonly<{ id: number; ok: true; preview: Preview }>
  | Readonly<{ id: number; ok: false; message: string }>;

type WorkerScope = {
  addEventListener(type: "message", listener: (event: MessageEvent<AuditionRenderRequest>) => void): void;
  postMessage(message: AuditionRenderResponse, transfer?: Transferable[]): void;
};

const workerSelf = self as unknown as WorkerScope;
let previewer: Previewer | null = null;

workerSelf.addEventListener("message", ({ data: { id, wasmModule, sampleRate, preview: request } }) => {
  try {
    if (previewer?.sampleRate !== sampleRate) previewer = new Previewer(wasmModule, sampleRate);
    const preview = previewer.render(request);
    workerSelf.postMessage({ id, ok: true, preview }, [preview.left.buffer, preview.right.buffer]);
  } catch (error) {
    workerSelf.postMessage({ id, ok: false, message: error instanceof Error ? error.message : String(error) });
  }
});
