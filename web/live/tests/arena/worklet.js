import { ScoreReader } from "./probe.js";

class Probe extends AudioWorkletProcessor {
  constructor({ processorOptions: { memory, reader, module } }) {
    super();
    try {
      this.scores = new ScoreReader(memory, reader, module, { spectest: { print_char() {} } });
    } catch (error) {
      this.port.postMessage({ startupFailure: error.name });
      return;
    }
    this.blocks = 0;
    this.expected = 0;
    this.port.postMessage("ready");
  }
  process() {
    const scores = this.scores;
    if (!scores) return false;
    const decided = scores.boundary();
    if (decided && scores.a[9] === 1) this.expected = scores.a[8] % 2 ? 0.25 : 0.75;
    this.blocks++;
    if (scores.engine.player_base()) {
      const gain = scores.engine.window(0);
      if (!(Math.abs(gain - this.expected) < 1e-12)) throw Error(`Wrong gain: ${gain}`);
    }
    if (decided) this.port.postMessage(this.blocks);
    return true;
  }
}
registerProcessor("arena-probe", Probe);
