import type { SampleLoad } from "./sample-loader.js";

type RecordedSample = Readonly<{ name: string; slot: number; channels: 1 | 2 }>;
export function loadRecording(ctx: BaseAudioContext, sample: RecordedSample, signal?: AbortSignal): Promise<SampleLoad>;
export function sendSampleBank(
  ctx: BaseAudioContext,
  port: { postMessage(message: unknown, transfer?: Transferable[]): void },
  samples: readonly (RecordedSample & { frames: number })[],
  signal?: AbortSignal,
): Promise<void[]>;
