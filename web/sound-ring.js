// The sound on its way from the engine, which renders ahead in a worker, to the audio
// callback, which only copies. See "The ring" in docs/plans/2026-12-29-sounds-in-the-editor.md.
//
// Frames are counted from the first that the engine renders, in 32 bits, and are compared
// by their difference. A new run goes on counting where the last one ended that could be heard.
export const BLOCK_FRAMES = 128;

const SHORTEST_LEAD_SECONDS = 0.06;
const LONGEST_LEAD_SECONDS = 0.2;
const LEAD_STEP_SECONDS = 0.02;

// Each word has one writer, but for MAIL, to which all senders add.
/** Page: the run that is to be heard, or 0 for silence. */
const WANTED = 0;
/** Engine: the run that can be heard. */
const RUN = 1;
/** Engine: the first frame of that run. */
const BEGIN = 2;
/** Engine: the frame up to which there is sound. */
const WRITTEN = 3;
/** Callback: the run that it is in. */
const HEARD = 4;
/** Callback: the frame that it takes next. */
const NEXT = 5;
/** Callback: how far the frames of the audio context are ahead of those of the ring. */
const LATE = 6;
/** Callback: how often sound was due and was not there. */
const MISSES = 7;
/** Engine: how many frames it stays ahead. */
const LEAD = 8;
/** Senders: how many messages they have sent to the engine. */
const MAIL = 9;
/** Page: this run and those before it were stopped. */
const STOPPED = 10;
const WORDS = 11;

/** The memory that the three share. */
export function createRing(sampleRate) {
  // What is left of the old run, the beginning of the new one, and the block that is just heard.
  const needed = 2 * longestLead(sampleRate) + BLOCK_FRAMES;
  // A power of two, so that frame numbers may wrap.
  const frames = 2 ** Math.ceil(Math.log2(needed));
  return {
    words: new SharedArrayBuffer(WORDS * Int32Array.BYTES_PER_ELEMENT),
    // Left and right in turn.
    samples: new SharedArrayBuffer(2 * frames * Float32Array.BYTES_PER_ELEMENT),
  };
}

function longestLead(sampleRate) {
  return blocks(LONGEST_LEAD_SECONDS * sampleRate);
}

/** Frame `frame` is at `2 * (frame & mask)`. */
function maskOf(samples) {
  return samples.length / 2 - 1;
}

/** The page's side: what is to be heard, and what has been. */
export class RingControl {
  constructor(ring) {
    this.words = new Int32Array(ring.words);
  }

  /** Hear `run` as soon as it is there, and until then what sounds now. */
  want(run) {
    Atomics.store(this.words, WANTED, run);
  }

  /** Silence at once. `want` with the same run goes on at the next frame. */
  hush() {
    Atomics.store(this.words, WANTED, 0);
  }

  /** Silence at once, and nothing of `run` or of an earlier one is heard any more. */
  stop(run) {
    this.hush();
    Atomics.store(this.words, STOPPED, run);
  }

  /**
   * What became of frame `frame` of `run`: the frame of the audio context at which it was
   * heard, in 32 bits, "ahead" if that is still to come, or "gone" if its run is over.
   */
  heard(run, frame) {
    // The callback writes these in the opposite order.
    const next = Atomics.load(this.words, NEXT);
    const late = Atomics.load(this.words, LATE);
    const heard = Atomics.load(this.words, HEARD);
    if (heard === run) return ((next - frame) | 0) > 0 ? (frame + late) | 0 : "ahead";
    return heard > run ? "gone" : "ahead";
  }

  /** How many frames are to be taken before `frame` is heard. */
  until(frame) {
    return (frame - Atomics.load(this.words, NEXT)) | 0;
  }

  statistics() {
    return { misses: Atomics.load(this.words, MISSES), leadFrames: Atomics.load(this.words, LEAD) };
  }
}

/** Say that a message to the engine is on its way. It is not in its event loop all the time. */
export function announce(ring) {
  const words = new Int32Array(ring.words);
  Atomics.add(words, MAIL, 1);
  Atomics.notify(words, MAIL);
}

/** The engine's side. */
export class RingWriter {
  constructor(ring, sampleRate) {
    this.words = new Int32Array(ring.words);
    this.samples = new Float32Array(ring.samples);
    this.mask = maskOf(this.samples);
    this.step = blocks(LEAD_STEP_SECONDS * sampleRate);
    this.longest = longestLead(sampleRate);
    this.lead = blocks(SHORTEST_LEAD_SECONDS * sampleRate);
    this.misses = 0;
    /** The frame that is written next, whether or not it was published. */
    this.frame = 0;
    /** The run that is not whole yet, and its first frame. */
    this.coming = 0;
    this.begin = 0;
    Atomics.store(this.words, LEAD, this.lead);
  }

  /** What is written from now on is `run`. Nobody hears of it until its lead is there. */
  start(run) {
    // Nobody heard of the one that was coming, so this one takes its place.
    if (this.coming) this.frame = this.begin;
    this.coming = run;
    this.begin = this.frame;
  }

  /** Whether a block is missing. */
  isDue() {
    const from = this.coming ? this.begin : Atomics.load(this.words, NEXT);
    return ((from + this.lead - this.frame) | 0) > 0;
  }

  /** Write a block, whose samples `left` and `right` give by their index. */
  write(left, right) {
    let at = 2 * (this.frame & this.mask);
    for (let i = 0; i < BLOCK_FRAMES; i++) {
      this.samples[at++] = left(i);
      this.samples[at++] = right(i);
    }
    this.frame = (this.frame + BLOCK_FRAMES) | 0;
    if (this.coming) {
      if (this.isDue()) return;
      Atomics.store(this.words, BEGIN, this.begin);
      Atomics.store(this.words, RUN, this.coming);
      this.coming = 0;
    }
    // After the run, as the frames would otherwise be taken for those of the old one.
    Atomics.store(this.words, WRITTEN, this.frame);
  }

  /** Go further ahead if sound was missing. */
  learn() {
    const misses = Atomics.load(this.words, MISSES);
    if (misses === this.misses) return;
    this.misses = misses;
    this.lead = Math.min(this.longest, this.lead + this.step);
    Atomics.store(this.words, LEAD, this.lead);
  }

  isSilent() {
    return Atomics.load(this.words, WANTED) === 0;
  }

  mail() {
    return Atomics.load(this.words, MAIL);
  }

  /** Sleep until a message is announced, if there were `mail`, or for `milliseconds`. */
  sleep(mail, milliseconds) {
    Atomics.wait(this.words, MAIL, mail, milliseconds);
  }
}

function blocks(frames) {
  return Math.ceil(frames / BLOCK_FRAMES) * BLOCK_FRAMES;
}

/** The callback's side. Allocates nothing. */
export class RingReader {
  constructor(ring) {
    this.words = new Int32Array(ring.words);
    this.samples = new Float32Array(ring.samples);
    this.mask = maskOf(this.samples);
    this.run = 0;
    this.begin = 0;
    this.next = 0;
    this.sounds = false;
    this.lastLeft = 0;
    this.lastRight = 0;
  }

  /** Fill the block that starts at `contextFrame`. */
  read(left, right, contextFrame) {
    const { words } = this;
    const count = left.length;
    // Before the run: its frames are published after it.
    const written = Atomics.load(words, WRITTEN);
    const run = Atomics.load(words, RUN);
    const wanted = Atomics.load(words, WANTED);
    const jumps = run !== this.run && run === wanted;
    if (jumps) this.goTo(run);
    // Once there is another run, the frames that follow may be of that. Until then the old
    // one is heard if it was sounding, but it does not come back. A stop may be over before
    // the callback comes, so `sounds` does not tell of it. It was written before `wanted`.
    const isWanted = run === this.run && wanted !== 0 &&
      (wanted === run || (this.sounds && run > Atomics.load(words, STOPPED)));
    const isThere = isWanted && ((written - this.next) | 0) >= count;
    const stops = this.sounds && (jumps || !isThere);
    if (isThere) this.copy(left, right, contextFrame, !this.sounds && this.next !== this.begin);
    else {
      left.fill(0);
      right.fill(0);
      if (this.sounds && !jumps && wanted === this.run) Atomics.store(words, MISSES, words[MISSES] + 1);
    }
    if (stops) this.fadeOut(left, right);
    this.sounds = isThere;
    if (isThere) {
      const at = 2 * ((this.next - 1) & this.mask);
      this.lastLeft = this.samples[at];
      this.lastRight = this.samples[at + 1];
    }
  }

  /**
   * Go to the beginning of `run`. If the engine writes another one just now, this is the
   * beginning of that. Then the page wants that one already, and the next block goes there.
   */
  goTo(run) {
    this.run = run;
    this.begin = Atomics.load(this.words, BEGIN);
    this.next = this.begin;
    Atomics.store(this.words, HEARD, run);
    Atomics.store(this.words, NEXT, this.begin);
  }

  copy(left, right, contextFrame, fadesIn) {
    const { samples, mask, words, next } = this;
    const count = left.length;
    for (let i = 0; i < count; i++) {
      const at = 2 * ((next + i) & mask);
      const gain = fadesIn ? (i + 1) / count : 1;
      left[i] = gain * samples[at];
      right[i] = gain * samples[at + 1];
    }
    this.next = (next + count) | 0;
    Atomics.store(words, LATE, (contextFrame - next) | 0);
    Atomics.store(words, NEXT, this.next);
  }

  /** From the last value to 0, so that it does not click. */
  fadeOut(left, right) {
    const count = left.length;
    for (let i = 0; i < count; i++) {
      const gain = 1 - (i + 1) / count;
      left[i] += gain * this.lastLeft;
      right[i] += gain * this.lastRight;
    }
  }
}
