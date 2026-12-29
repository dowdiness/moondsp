import { expect, test } from "@playwright/test";
import type { PlayerSnapshot } from "../src/playback-protocol";
import { Transport } from "../src/transport";
import { RATE, ScorePlayer } from "./score-player";

const LOUD = 'note("60*8")';
/** A quarter of a second long. */
const SONG = 'song(bpm(960), section("a", 1, note("60 62")), part("1", "a"))';

class Session {
  readonly shown: PlayerSnapshot[] = [];
  readonly player = new ScorePlayer(true, report => {
    if (report.type === "status") this.transport.status(report);
    else if (report.type === "observations") this.transport.observed(report);
    else if (report.refusal) this.transport.refused(report.id);
  });
  readonly transport: Transport = new Transport(this.player.control, RATE, snapshot => this.shown.push(snapshot));
  private id = 0;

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
  expect(session.transport.take("onsets")).toEqual([]);
  // A text that was on its way when it was stopped begins its run, but nobody hears of it.
  session.transport.start();
  const late = session.transport.runFor(90);
  session.transport.stop();
  session.player.send(90, late, LOUD);
  expect(session.sounds(60)).toBe(false);
  expect(session.shown.length).toBe(length);
});

test("notes and values are told when they are heard, with the frame at which that was", () => {
  const session = new Session();
  session.start('note("60*8").lpf(sine.range(200, 2000))');
  const eighth = RATE / 4;
  const taken: number[] = [];
  let context = 0;
  for (let i = 0; i < 300; i++) {
    session.player.listen(1);
    context += 128;
    const onsets = session.transport.take("onsets").map(([at]) => at);
    expect(onsets.every(at => at < context && at >= context - 128)).toBe(true);
    taken.push(...onsets);
    expect(session.transport.take("signals").every(([at]) => at < context && at >= context - 128)).toBe(true);
  }
  expect(taken).toEqual([0, 1, 2, 3].map(i => i * eighth).filter(at => at < context));
});
