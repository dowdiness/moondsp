export function decodeRecordedSample(ctx: BaseAudioContext, name: string, signal?: AbortSignal): Promise<AudioBuffer>;
export function sendSampleBank(
  ctx: BaseAudioContext,
  port: MessagePort,
  samples: readonly { name: string; slot: number; frames: number; channels: 1 | 2 }[],
  signal?: AbortSignal,
): Promise<void[]>;
