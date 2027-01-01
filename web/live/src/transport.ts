import type { RingControl } from "../../sound-ring.js";
import type { PlayerSnapshot } from "./playback-protocol";
import type { EngineReport } from "./score-engine";

/** One playing of the music from its beginning, by its number. */
type Run = Readonly<{ number: number; isPaused: boolean }>;
/** `texts` were sent for it and not refused. The first that the engine takes begins it. */
type AskedRun = Run & Readonly<{ texts: readonly number[] }>;

type Report<T extends EngineReport["type"]> = Extract<EngineReport, { type: T }>;
type Row = Readonly<{ run: number; fields: readonly number[] }>;

/** So many rows that were heard are kept if nobody looks at the page. */
const MOST_ROWS = 256;
const SHORTEST_WAIT_MS = 5;

/**
 * What is to be heard, and what is. The engine is ahead of both, so its reports are kept until
 * the callback has taken their frame.
 */
export class Transport {
  private newest = 0;
  /** They were asked for, and the engine has not begun them. The old one goes on meanwhile. */
  private asked: AskedRun[] = [];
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
    if (!this.wanted) this.ask(true);
    const run = this.asked.pop();
    if (run) this.asked.push({ ...run, texts: [...run.texts, id] });
    return this.wanted!.number;
  }

  /** Go on. After the end this needs a new run of the same score, whose number it returns. */
  play(id: number): "goes-on" | "nothing-to-play" | number {
    if (!this.wanted) return "nothing-to-play";
    if (!this.asked.length && this.heard?.state !== "Playing") {
      this.start();
      return this.runFor(id);
    }
    this.setPaused(false);
    return "goes-on";
  }

  pause(): "paused" | "nothing-to-play" {
    if (!this.wanted) return "nothing-to-play";
    this.setPaused(true);
    return "paused";
  }

  /** Nothing that was asked for or that plays is heard any more. */
  stop(): void {
    clearTimeout(this.timer);
    this.timer = undefined;
    this.asked = [];
    this.playing = this.heard = null;
    this.coming = [];
    this.rows.onsets = [];
    this.rows.signals = [];
    this.control.stop(this.newest);
  }

  /** Text `id` is not played. */
  refused(id: number): void {
    this.asked = this.asked.flatMap(run => {
      if (!run.texts.includes(id)) return [run];
      const texts = run.texts.filter(text => text !== id);
      return texts.length ? [{ ...run, texts }] : [];
    });
    this.apply();
  }

  status(report: Report<"status">): void {
    const begun = this.asked.find(({ number }) => number === report.run);
    if (begun) {
      this.playing = begun;
      this.asked = this.asked.filter(({ number }) => number > begun.number);
      this.coming = [];
      this.hear(report.snapshot);
      return;
    }
    if (this.playing?.number !== report.run) return;
    this.coming.push(report);
    if (this.playing.isPaused && this.heard) {
      // A change that comes while paused is shown at once, where the music stands.
      const { cyclePosition, parts, samplePosition, state } = this.heard;
      this.hear({ ...report.snapshot, cyclePosition, parts, samplePosition, state });
    }
    this.listen();
  }

  observed({ run, onsets, signals }: Report<"observations">): void {
    // Not those of a run that was stopped.
    if (this.playing?.number !== run) return;
    for (const [rows, more] of [["onsets", onsets], ["signals", signals]] as const) {
      const all = [...this.rows[rows], ...more.map(fields => ({ run, fields }))];
      const ahead = all.findIndex(({ run, fields }) => this.control.heard(run, fields[0]) === "ahead");
      this.rows[rows] = all.slice(Math.max(0, (ahead < 0 ? all.length : ahead) - MOST_ROWS));
    }
  }

  /**
   * The rows that have been heard, with the frame of the audio context instead of theirs.
   * That is now at about `contextFrame`.
   */
  take(kind: "onsets" | "signals", contextFrame: number): number[][] {
    const heard: number[][] = [];
    this.rows[kind] = this.rows[kind].filter(({ run, fields: [frame, ...rest] }) => {
      const at = this.control.heard(run, frame);
      if (typeof at === "number") heard.push([contextFrame + ((at - contextFrame) | 0), ...rest]);
      return at === "ahead";
    });
    return heard;
  }

  /** The run that is to be heard: the one that was asked for last, unless it was refused. */
  private get wanted(): Run | null {
    return this.asked.at(-1) ?? this.playing;
  }

  private ask(isPaused: boolean): void {
    this.newest += 1;
    // The texts from now on belong to the new run, so one that has none never begins.
    const asked = this.asked.filter(({ texts }) => texts.length);
    this.asked = [...asked, { number: this.newest, isPaused, texts: [] }];
    this.apply();
  }

  private setPaused(isPaused: boolean): void {
    // All of them, as any may be the one that is left if the others are refused.
    this.asked = this.asked.map(run => ({ ...run, isPaused }));
    if (this.playing) this.playing = { ...this.playing, isPaused };
    this.apply();
    if (this.heard) this.hear(this.heard);
    this.listen();
  }

  private apply(): void {
    const run = this.wanted;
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
