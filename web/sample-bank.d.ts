export function hasRecordedSample(name: string): boolean;
export function decodeRecordedSample(ctx: BaseAudioContext, name: string, signal?: AbortSignal): Promise<AudioBuffer>;
export function sendSampleBank(ctx: BaseAudioContext, port: MessagePort, signal?: AbortSignal): Promise<void[]>;
