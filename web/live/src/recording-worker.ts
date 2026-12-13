import { prepare_recording, type ChannelPolicy } from "./generated/authoring.js";

export type PreparedRecording = Readonly<{ pcm: Float32Array<ArrayBuffer>; channels: 1 | 2; sampleRate: number }>;

self.onmessage = async ({ data }: MessageEvent<{ file: File; rate: number; policy: ChannelPolicy }>) => {
  try {
    const bytes = new Uint8Array(await data.file.arrayBuffer());
    prepare_recording(bytes, data.rate, data.policy, (samples, channels) => {
      const pcm = new Float32Array(samples);
      self.postMessage({ pcm, channels, sampleRate: data.rate } satisfies PreparedRecording, { transfer: [pcm.buffer] });
    }, reason => self.postMessage(reason));
  } catch (error) {
    self.postMessage(String(error));
  }
};
