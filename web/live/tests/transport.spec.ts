import { expect, test } from "@playwright/test";
import type { PlayerSnapshot } from "../src/playback-protocol";
import { Transport } from "../src/transport";
import { RATE, ScorePlayer } from "./score-player";

const LOUD = 'note("60*8")';
/** A quarter of a second long. */
const SONG = 'song(bpm(960), section("a", 1, note("60 62")), part("1", "a"))';

class Session {
  readonly shown: PlayerSnapshot[] = [];
  readonly player: ScorePlayer;
  readonly transport: Transport;
  private id = 0;

  /** `begin` is the frame of the audio context at which it starts. */
  constructor(begin = 0) {
    this.player = new ScorePlayer(true, report => {
      if (report.type === "status") this.transport.status(report);
      else if (report.type === "observations") this.transport.observed(report);
      else if (report.refusal) this.transport.refused(report.id);
    }, begin);
    this.transport = new Transport(this.player.control, RATE, snapshot => this.shown.push(snapshot));
  }

  /** As the page does: a text is given its run when it is sent. */
  text(text: string): void {
    const id = ++this.id;
    this.player.send(id, this.transport.runFor(id), text);
  }
  start(text: string): void {
    this.transport.start();
    this.text(text);
  }
  play(): "goes-on" | "nothing-to-play" | "again" {
    const id = ++this.id;
    const answer = this.transport.play(id);
    if (typeof answer === "string") return answer;
    this.player.send(id, answer, null);
    return "again";
  }
  sounds(blocks: number): boolean { return this.player.listen(blocks).some(sample => sample !== 0); }
  /** Also lets the timers of the page run. */
  async listen(blocks: number): Promise<void> {
    this.player.listen(blocks);
    await new Promise(resolve => setTimeout(resolve, 80));
  }
  get state() { return this.shown.at(-1)?.state; }
}

test("a pause is silent at once and goes on where it was, also before the first note", () => {
  const session = new Session();
  expect(session.transport.pause()).toBe("nothing-to-play");
  expect(session.play()).toBe("nothing-to-play");
  session.transport.start();
  session.transport.pause();
  session.text(LOUD);
  expect(session.state).toBe("Paused");
  expect(session.sounds(50)).toBe(false);
  expect(session.play()).toBe("goes-on");
  expect(session.state).toBe("Playing");
  expect(session.sounds(10)).toBe(true);
  session.transport.pause();
  session.player.listen(1);
  expect(session.sounds(50)).toBe(false);
  session.play();
  expect(session.sounds(10)).toBe(true);
});

test("a position and the end are shown when they are heard, not when they are rendered", async () => {
  const session = new Session();
  session.start(SONG);
  await session.listen(1);
  expect(session.shown).toEqual([expect.objectContaining({ state: "Playing", samplePosition: 0 })]);
  // It ends in block 94, which is rendered 23 blocks before it is heard.
  await session.listen(80);
  const ended = session.player.reportsOf("status").some(({ snapshot }) => snapshot.state === "Ended");
  expect(ended).toBe(true);
  expect(session.state).toBe("Playing");
  await session.listen(20);
  expect(session.state).toBe("Ended");
  expect(session.play()).toBe("again");
  expect(session.state).toBe("Playing");
  expect(session.sounds(10)).toBe(true);
});

test("a change while paused is shown at once, and the music stays where it is", async () => {
  const session = new Session();
  session.start(LOUD);
  await session.listen(100);
  session.transport.pause();
  const { samplePosition } = session.shown.at(-1)!;
  session.text(`bpm(90); ${LOUD}`);
  expect(session.shown.at(-1)).toMatchObject({ state: "Paused", samplePosition, tempo: 90 });
});

test("the parts of a song are told where the music stands, also after a change while paused", async () => {
  const song = (bpm: number) => `bpm(${bpm}); song(section("a", 1/8, note("60")), section("b", 4, note("62")), part("intro", "a"), part("verse", "b"))`;
  const session = new Session();
  session.start(song(480));
  await session.listen(1);
  expect(session.shown.at(-1)!.parts).toEqual([{ id: "intro", cycle: 0 }]);
  // A cycle lasts 187.5 blocks at 480 bpm.
  await session.listen(250);
  const { cyclePosition, parts } = session.shown.at(-1)!;
  expect(parts).toEqual([{ id: "verse", cycle: Math.floor(cyclePosition - 1 / 8) }]);
  session.transport.pause();
  session.text(song(240));
  expect(session.shown.at(-1)).toMatchObject({ state: "Paused", cyclePosition, parts, tempo: 240 });
});

test("a start that is refused gives the old run back, playing or paused", () => {
  for (const isPaused of [false, true]) {
    const session = new Session();
    session.start(LOUD);
    session.player.listen(50);
    if (isPaused) session.transport.pause();
    session.transport.start();
    const id = 100;
    session.transport.runFor(id);
    session.player.listen(5);
    session.transport.refused(id);
    expect(session.sounds(1) && session.sounds(50)).toBe(!isPaused);
    expect(session.state).toBe(isPaused ? "Paused" : "Playing");
  }
});

test("a text that is sent after a start that is refused begins the run", () => {
  const session = new Session();
  session.transport.start();
  const run = session.transport.runFor(50);
  expect(session.transport.runFor(51)).toBe(run);
  session.transport.refused(50);
  session.player.send(51, run, LOUD);
  expect(session.state).toBe("Playing");
  expect(session.sounds(10)).toBe(true);
});

test("the last text of a run is refused, and an earlier one begins it", () => {
  const session = new Session();
  session.transport.start();
  const run = session.transport.runFor(50);
  session.transport.runFor(51);
  session.transport.refused(51);
  session.player.send(50, run, LOUD);
  expect(session.state).toBe("Playing");
  expect(session.sounds(60)).toBe(true);
});

test("the last of two starts is refused, and the one before is heard", () => {
  // The engine begins the first of them before the refusal or after it.
  for (const isEarly of [true, false]) {
    const session = new Session();
    session.start(LOUD);
    session.player.listen(60);
    session.transport.start();
    const run = session.transport.runFor(50);
    session.transport.start();
    expect(session.transport.runFor(51)).toBe(run + 1);
    if (isEarly) session.player.send(50, run, SONG);
    session.transport.refused(51);
    if (!isEarly) session.player.send(50, run, SONG);
    expect(session.shown.at(-1)).toMatchObject({ state: "Playing", mode: "song" });
    session.player.listen(1);
    expect(session.sounds(60)).toBe(true);
    // An edit belongs to the run that plays, and the next start to a new one.
    expect(session.transport.runFor(52)).toBe(run);
    session.transport.start();
    expect(session.transport.runFor(53)).toBe(run + 2);
  }
});

test("a start whose text was never sent does not come back", () => {
  const session = new Session();
  session.start(LOUD);
  session.player.listen(60);
  // The text of the first waited for the compiler, and that of the second took its place.
  session.transport.start();
  session.transport.start();
  session.transport.runFor(50);
  session.transport.refused(50);
  expect(session.sounds(60)).toBe(true);
});

test("a pause also holds the old run if the start it came after is refused", () => {
  const session = new Session();
  session.start(LOUD);
  session.player.listen(60);
  session.transport.start();
  session.transport.runFor(50);
  session.transport.pause();
  session.transport.refused(50);
  session.player.listen(1);
  expect(session.sounds(60)).toBe(false);
  expect(session.state).toBe("Paused");
  expect(session.play()).toBe("goes-on");
  expect(session.sounds(60)).toBe(true);
});

test("a text without a run is ready to be played", () => {
  const session = new Session();
  session.text(LOUD);
  expect(session.state).toBe("Paused");
  expect(session.sounds(50)).toBe(false);
  expect(session.play()).toBe("goes-on");
  expect(session.sounds(10)).toBe(true);
});

test("nothing of a stopped run is heard, shown or observed any more", async () => {
  const session = new Session();
  session.start(LOUD);
  session.player.listen(60);
  session.transport.stop();
  const { length } = session.shown;
  await session.listen(60);
  expect(session.shown.length).toBe(length);
  expect(session.transport.take("onsets", 0)).toEqual([]);
  // A text that was on its way when it was stopped begins its run, but nobody hears of it.
  session.transport.start();
  const late = session.transport.runFor(90);
  session.transport.stop();
  session.player.send(90, late, LOUD);
  expect(session.sounds(60)).toBe(false);
  expect(session.shown.length).toBe(length);
});

test("notes and values are told when they are heard, with the frame at which that was", () => {
  const eighth = RATE / 4;
  // Also when the audio has run for more than 12 hours.
  for (const begin of [0, 2 ** 31 - 128 * 100, 2 ** 32 + 2 ** 31 - 128 * 100]) {
    const session = new Session(begin);
    session.start('note("60*8").lpf(sine.range(200, 2000))');
    const taken: number[] = [];
    let context = begin;
    for (let i = 0; i < 300; i++) {
      session.player.listen(1);
      context += 128;
      const onsets = session.transport.take("onsets", context).map(([at]) => at);
      expect(onsets.every(at => at < context && at >= context - 128)).toBe(true);
      taken.push(...onsets);
      const signals = session.transport.take("signals", context);
      expect(signals.every(([at]) => at < context && at >= context - 128)).toBe(true);
    }
    expect(taken).toEqual([0, 1, 2, 3].map(i => begin + i * eighth).filter(at => at < context));
  }
});

test("values that are still to be heard are kept, however many there are", () => {
  const session = new Session();
  const voices = Array.from({ length: 20 }, (_, i) => `note("${40 + i}").lpf(sine.range(${200 + i}, 2000))`);
  session.start(`stack(${voices.join(", ")})`);
  // The callback is late seven times, so the engine goes 200 ms ahead.
  for (let i = 0; i < 7; i++) {
    session.player.listen(60);
    session.player.miss();
  }
  session.player.listen(1);
  expect(session.player.control.statistics().leadFrames).toBe(75 * 128);
  session.transport.take("signals", 0);
  let taken = 0;
  for (let i = 0; i < 400; i++) {
    session.player.listen(1);
    taken += session.transport.take("signals", 0).length;
  }
  expect(taken).toBe(20 * 400 / 4);
});

test("of what was heard while nobody looked the newest is kept", () => {
  const session = new Session();
  session.start('note("60*8").lpf(sine.range(200, 2000))');
  session.player.listen(3000);
  const taken = session.transport.take("signals", 0);
  expect(taken.length).toBeGreaterThanOrEqual(256);
  expect(taken.length).toBeLessThan(300);
  expect(taken.at(-1)![0]).toBeGreaterThan(2990 * 128);
});
