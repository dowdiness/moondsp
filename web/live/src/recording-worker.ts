import { prepare_recording } from "./generated/authoring.js";

self.onmessage = async ({ data }: MessageEvent<{ file: File; rate: number }>) => {
  try {
    const bytes = new Uint8Array(await data.file.arrayBuffer());
    prepare_recording(bytes, data.rate, samples => {
      const pcm = Float32Array.from(samples);
      self.postMessage(pcm, { transfer: [pcm.buffer] });
    }, reason => self.postMessage(reason));
  } catch (error) {
    self.postMessage(String(error));
  }
};
