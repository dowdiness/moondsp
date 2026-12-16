// Measurement only. A missed callback must leave a hole, not shift the PCM.
class OutputTap extends AudioWorkletProcessor {
  constructor(options) {
    super();
    this.capture = options.processorOptions;
    this.count = 0;
  }
  process([channels]) {
    const { frames, pcm, overflow } = this.capture;
    const block = this.count++;
    if (block >= frames.length) {
      Atomics.store(overflow, 0, 1);
    } else if (channels.length === 2 && channels[0].length === 128 && channels[1].length === 128) {
      frames[block] = currentFrame;
      pcm.set(channels[0], block * 256);
      pcm.set(channels[1], block * 256 + 128);
    }
    return true;
  }
}
registerProcessor('output-tap', OutputTap);
