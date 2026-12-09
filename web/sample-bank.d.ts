export function decodeRecordedSample(ctx: BaseAudioContext, name: string, signal?: AbortSignal): Promise<AudioBuffer>;
export function sendSampleBank(
  ctx: BaseAudioContext,
  port: MessagePort,
  names: readonly string[],
  signal?: AbortSignal,
): Promise<void[]>;
