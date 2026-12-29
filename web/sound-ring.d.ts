export const BLOCK_FRAMES: number;
export type SoundRing = Readonly<{ words: SharedArrayBuffer; samples: SharedArrayBuffer }>;
export function createRing(sampleRate: number): SoundRing;
export function announce(ring: SoundRing): void;
export class RingControl {
  constructor(ring: SoundRing);
  want(run: number): void;
  hush(): void;
  stop(run: number): void;
  /** A frame of the audio context, in 32 bits. */
  heard(run: number, frame: number): number | "ahead" | "gone";
  until(frame: number): number;
  statistics(): { misses: number; leadFrames: number };
}
export class RingWriter {
  constructor(ring: SoundRing, sampleRate: number);
  readonly frame: number;
  readonly lead: number;
  start(run: number): void;
  isDue(): boolean;
  write(left: (index: number) => number, right: (index: number) => number): void;
  learn(): void;
  isSilent(): boolean;
  mail(): number;
  sleep(mail: number, milliseconds: number): void;
}
export class RingReader {
  constructor(ring: SoundRing);
  readonly run: number;
  readonly begin: number;
  readonly next: number;
  read(left: Float32Array, right: Float32Array, contextFrame: number): void;
  copy(left: Float32Array, right: Float32Array, contextFrame: number, fadesIn: boolean): void;
}
