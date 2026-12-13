export function decodeRecordedSample(ctx: BaseAudioContext, name: string, signal?: AbortSignal): Promise<AudioBuffer>;
export function sendSampleBank(
  ctx: BaseAudioContext,
  port: MessagePort,
  samples: readonly { name: string; slot: number; frames: number }[],
  signal?: AbortSignal,
): Promise<void[]>;
