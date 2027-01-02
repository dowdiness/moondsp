import { ScoreProgram } from "../src/score-program";

// A browser's clock can be as coarse as a millisecond.
const BLOCKS_AT_A_TIME = 16;

/** Render a text as fast as it goes, and say how long a block took, in milliseconds. */
self.onmessage = ({ data }: MessageEvent<{ module: WebAssembly.Module; text: string; milliseconds: number }>) => {
  const program = new ScoreProgram(data.module, 48000, () => {});
  const score = program.compile({ text: data.text });
  const refusal = "words" in score ? program.take(score, "beginning") : score;
  if (refusal) return postMessage({ refused: refusal.message });
  const render = (milliseconds: number) => {
    const start = performance.now();
    let blocks = 0, longestOfSixteen = 0, now = start;
    while (now - start < milliseconds) {
      for (let i = 0; i < BLOCKS_AT_A_TIME; i++) program.process();
      blocks += BLOCKS_AT_A_TIME;
      const then = now;
      now = performance.now();
      longestOfSixteen = Math.max(longestOfSixteen, (now - then) / BLOCKS_AT_A_TIME);
    }
    return { mean: (now - start) / blocks, longestOfSixteen };
  };
  render(300);
  postMessage(render(data.milliseconds));
};
