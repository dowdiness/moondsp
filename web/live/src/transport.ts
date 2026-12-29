import type { RingControl } from "../../sound-ring.js";
import type { PlayerSnapshot } from "./playback-protocol";
import type { EngineReport } from "./score-engine";

/** One playing of the music from its beginning, by its number. */
type Run = Readonly<{ number: number; isPaused: boolean }>;
/** `last` is the newest text that was sent for it. */
type AskedRun = Run & Readonly<{ last: number }>;

type Report<T extends EngineReport["type"]> = Extract<EngineReport, { type: T }>;
type Row = Readonly<{ run: number; fields: readonly number[] }>;

/** Rows wait here if nobody looks at the page. */
const MOST_ROWS = 256;
const SHORTEST_WAIT_MS = 5;

/**
 * What is to be heard, and what is. The engine is ahead of both, so its reports are kept until
 * the callback has taken their frame.
 */
export class Transport {
  private newest = 0;
  /** It was asked for, and the engine has not begun it. The old one goes on meanwhile. */
  private asked: AskedRun | null = null;
  private playing: Run | null = null;
  private heard: PlayerSnapshot | null = null;
  private coming: Report<"status">[] = [];
  private readonly rows = { onsets: [] as Row[], signals: [] as Row[] };
  private timer: ReturnType<typeof setTimeout> | undefined;

  constructor(
    private readonly control: RingControl,
    private readonly sampleRate: number,
    private readonly show: (snapshot: PlayerSnapshot) => void,
  ) {}

  /** Ask for a new run. The next text begins it. */
  start(): void {
    this.ask(false);
  }

  /** The run that text `id`, which is sent now, belongs to. If there is none, it gets a paused one. */
  runFor(id: number): number {
    if (!this.asked && !this.playing) this.ask(true);
    if (this.asked) this.asked = { ...this.asked, last: id };
    return (this.asked ?? this.playing!).number;
  }

  /** Go on. After the end this needs a new run of the same score, whose number it returns. */
  play(id: number): "goes-on" | "nothing-to-play" | number {
    if (!this.asked && !this.playing) return "nothing-to-play";
    if (!this.asked && this.heard?.state !== "Playing") {
      this.start();
      return this.runFor(id);
    }
    this.setPaused(false);
    return "goes-on";
  }

  pause(): "paused" | "nothing-to-play" {
    if (!this.asked && !this.playing) return "nothing-to-play";
    this.setPaused(true);
    return "paused";
  }

  /** Nothing that was asked for or that plays is heard any more. */
  stop(): void {
    clearTimeout(this.timer);
    this.timer = undefined;
    this.asked = this.playing = this.heard = null;
    this.coming = [];
    this.rows.onsets = [];
    this.rows.signals = [];
    this.control.stop(this.newest);
  }

  /** Text `id` is not played. */
  refused(id: number): void {
    // If a later one was sent for the same run, that one may begin it.
    if (this.asked?.last !== id) return;
    this.asked = null;
    this.apply();
  }

  status(report: Report<"status">): void {
    if (this.asked?.number === report.run) {
      const { number, isPaused } = this.asked;
      this.playing = { number, isPaused };
      this.asked = null;
      this.coming = [];
      this.hear(report.snapshot);
      return;
    }
    if (this.playing?.number !== report.run) return;
    this.coming.push(report);
    if (this.playing.isPaused && this.heard) {
      // A change that comes while paused is shown at once, where the music stands.
      const { cyclePosition, samplePosition, state } = this.heard;
      this.hear({ ...report.snapshot, cyclePosition, samplePosition, state });
    }
    this.listen();
  }

  observed({ run, onsets, signals }: Report<"observations">): void {
    // Not those of a run that was stopped.
    if (this.playing?.number !== run) return;
    for (const [rows, more] of [["onsets", onsets], ["signals", signals]] as const) {
      this.rows[rows].push(...more.map(fields => ({ run, fields })));
      this.rows[rows] = this.rows[rows].slice(-MOST_ROWS);
    }
  }

  /** The rows that have been heard, with the frame of the audio context instead of theirs. */
  take(kind: "onsets" | "signals"): number[][] {
    const heard: number[][] = [];
    this.rows[kind] = this.rows[kind].filter(({ run, fields: [frame, ...rest] }) => {
      const at = this.control.heard(run, frame);
      if (typeof at === "number") heard.push([at, ...rest]);
      return at === "ahead";
    });
    return heard;
  }

  private ask(isPaused: boolean): void {
    this.newest += 1;
    this.asked = { number: this.newest, isPaused, last: 0 };
    this.apply();
  }

  private setPaused(isPaused: boolean): void {
    if (this.asked) this.asked = { ...this.asked, isPaused };
    else if (this.playing) this.playing = { ...this.playing, isPaused };
    this.apply();
    if (this.heard) this.hear(this.heard);
    this.listen();
  }

  private apply(): void {
    const run = this.asked ?? this.playing;
    if (run && !run.isPaused) this.control.want(run.number);
    else this.control.hush();
  }

  /** Show what has been heard by now, and look again when the next report is due. */
  private listen(): void {
    clearTimeout(this.timer);
    this.timer = undefined;
    let newest: PlayerSnapshot | undefined;
    while (this.coming.length && this.control.heard(this.coming[0].run, this.coming[0].frame) !== "ahead") {
      newest = this.coming.shift()!.snapshot;
    }
    if (newest) this.hear(newest);
    if (!this.coming.length || this.playing?.isPaused) return;
    const wait = this.control.until(this.coming[0].frame) / this.sampleRate * 1000;
    this.timer = setTimeout(() => this.listen(), Math.max(wait, SHORTEST_WAIT_MS));
  }

  private hear(snapshot: PlayerSnapshot): void {
    this.heard = snapshot;
    const isPaused = this.playing?.isPaused && snapshot.state === "Playing";
    this.show(isPaused ? { ...snapshot, state: "Paused" } : snapshot);
  }
}
