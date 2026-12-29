import { RingReader } from "./sound-ring.js";

/** Lets the sound be heard that the engine rendered in its worker. */
class SoundRingProcessor extends AudioWorkletProcessor {
  constructor({ processorOptions }) {
    super();
    this.reader = new RingReader(processorOptions.ring);
  }

  process(_inputs, [[left, right]]) {
    this.reader.read(left, right, currentFrame);
    return true;
  }
}

registerProcessor("moondsp-sound-ring", SoundRingProcessor);
