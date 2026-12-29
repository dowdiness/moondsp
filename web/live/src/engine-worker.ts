import { RingWriter, type SoundRing } from "../../sound-ring.js";
import { ScoreEngine } from "./score-engine";

export type EngineSetup = Readonly<{
  module: WebAssembly.Module;
  sampleRate: number;
  ring: SoundRing;
  /** Compiled scores come from here, and everything else from the page. */
  compiler: MessagePort;
  observes: boolean;
}>;

const REST_MS = 5;

self.onmessage = ({ data }: MessageEvent<EngineSetup>) => {
  const { module, sampleRate, ring, compiler, observes } = data;
  const writer = new RingWriter(ring, sampleRate);
  const engine = new ScoreEngine(module, sampleRate, writer, message => postMessage(message), observes);
  const next = new MessageChannel();
  let received = 0;
  let isWorking = false;

  function goOn(): void {
    if (isWorking) return;
    isWorking = true;
    next.port2.postMessage(null);
  }
  // Messages can only come in between two calls, so it returns as soon as one is announced.
  next.port1.onmessage = () => {
    isWorking = false;
    for (;;) {
      const state = engine.work();
      if (state === "silent") return;
      if (writer.mail() !== received) return goOn();
      if (state === "ahead") writer.sleep(received, REST_MS);
    }
  };
  self.onmessage = compiler.onmessage = ({ data }: MessageEvent) => {
    received = (received + 1) | 0;
    engine.receive(data);
    goOn();
  };
  postMessage({ type: "ready" });
};
