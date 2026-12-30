export type SampleEntry = Readonly<{ name: string; root: number; missing: boolean }>;
/** The data of a sample, with channels in turn. One that the user added has an `id` for its receipt. */
export type SampleLoad = Readonly<{ type: "sample-load"; slot: number; id?: number; channels: 1 | 2; data: Float32Array<ArrayBuffer> }>;
/** Bank samples that are still on their way, and those that were refused (ADR-0026 Decision 5). */
export type SampleStatus = Readonly<{
  /** Samples the page is fetching or decoding, or the engine is copying. */
  loading: readonly string[];
  /** Samples the page could not fetch or decode, and why. */
  failed: readonly Readonly<{ name: string; reason: string }>[];
  overLimit: readonly Readonly<{ name: string; limit: string }>[];
}>;
export type SampleReport =
  | (Readonly<{ type: "sample-status" }> & SampleStatus)
  | Readonly<{ type: "sample-receipt"; id: number; name: string; refusal: string | null }>
  | Readonly<{ type: "error"; message: string }>;
export const SAMPLE_CHUNK: number;
export function pushText(wasm: WebAssembly.Exports, text: string): void;
export function commitSampleLayout(wasm: WebAssembly.Exports, entries: readonly SampleEntry[]): boolean;
export class SampleLoader {
  /** Of all samples, by their slot. */
  readonly names: readonly string[];
  constructor(wasm: WebAssembly.Exports, post: (message: SampleReport) => void);
  receive(message: { type: string }): void;
  installLayout(entries: readonly SampleEntry[]): void;
  step(budget?: number): boolean;
  status(): SampleStatus;
}
