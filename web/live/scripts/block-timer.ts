import { ScoreProgram } from "../src/score-program";

// A browser's clock can be as coarse as a millisecond.
const BLOCKS_AT_A_TIME = 16;

/** Render a text as fast as it goes, and say how long a block took, in milliseconds. */
self.onmessage = ({ data }: MessageEvent<{ module: WebAssembly.Module; text: string; milliseconds: number }>) => {
  const program = new ScoreProgram(data.module, 48000, () => {});
  const score = program.compile({ text: data.text });
  if (!("words" in score)) return postMessage({ refused: score.message });
  const refusal = program.take(score, "beginning");
  if (refusal) return postMessage({ refused: refusal.message });
  // Five to warm up, then 5 to 15 that count. Each `take` goes on from where the music is.
  const compiles: number[] = [], takes: number[] = [];
  const began = performance.now();
  for (let i = 0; i < 20 && (i < 10 || performance.now() - began < 10000); i++) {
    const start = performance.now();
    const again = program.compile({ text: data.text });
    const compiled = performance.now();
    if (!("words" in again)) throw new Error(again.message);
    const problem = program.take(again, "here");
    const taken = performance.now();
    if (problem) throw new Error(problem.message);
    for (let j = 0; j < 8; j++) program.process();
    if (i >= 5) {
      compiles.push(compiled - start);
      takes.push(taken - compiled);
    }
  }
  /** The shortest, the median and the longest, in milliseconds. */
  const spread = (times: number[]) => {
    times.sort((a, b) => a - b);
    return [times[0], times[times.length >> 1], times[times.length - 1]].map(time => Math.round(10 * time) / 10);
  };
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
  // `words` is all that is sent: some 40 more than those that the limit counts.
  postMessage({ ...render(data.milliseconds), compile: spread(compiles), take: spread(takes), words: score.words.length });
};
