// One page, one graph. Only the final worklet message publishes its header.
// Two words for currentFrame keep the clock exact beyond 2^32 samples.
export class Blocks {
  count = 0;
  size = 0;
  last = 0;
  ports = 0;
  jumps = 0;
  decisions = 0;
  id = 0;
  run = 0;
  code = 0;

  constructor(words) { this.words = words; }

  decision(id, code, run) {
    this.decisions++;
    this.id = id;
    this.code = code;
    this.run = run;
  }

  end(frame, frames) {
    const jump = this.count !== 0 && frame !== this.last + frames;
    if (jump) this.jumps++;
    if (!this.count || jump || this.id) {
      const p = 8 + 6 * this.size++;
      const a = this.words;
      if (p + 6 <= a.length) {
        a[p] = this.count;
        a[p + 1] = frame;
        a[p + 2] = frame / 4294967296;
        a[p + 3] = this.run;
        a[p + 4] = this.id;
        a[p + 5] = this.code;
      }
      this.id = this.code = this.run = 0;
    }
    this.count++;
    this.last = frame;
  }

  finish(frames) {
    const a = this.words;
    a[1] = this.size;
    a[2] = this.last;
    a[3] = this.last / 4294967296;
    a[4] = this.ports;
    a[5] = this.jumps;
    a[6] = this.decisions;
    a[7] = frames;
    Atomics.store(a, 0, this.count);
  }
}

// Non-render agents publish after each event, including a failed compilation.
export function record(words, event, run = 0, id = 0, value = 0) {
  const n = words[0];
  const p = 1 + 4 * n;
  if (p + 4 <= words.length) {
    words[p] = event;
    words[p + 1] = run;
    words[p + 2] = id;
    words[p + 3] = value;
  }
  Atomics.store(words, 0, n + 1);
}

export const EDIT = 1, APPLIED = 2, SUBMIT = 3, COMPILE = 4, PUBLISHED = 5,
  PROBLEM = 6, EXPIRED = 7, SUPERSEDED = 8, DELIVER = 9, STOP = 10;
