import { Draft } from "../src/authoring";
import { expect, test } from "@playwright/test";
import { BLOCK_FRAMES } from "../../sound-ring.js";
import { ScoreProgram } from "../src/score-program";
import { compile, RATE, ScorePlayer, wasm } from "./score-player";

/** A score that is started and played by itself, block by block. */
function alone(text: string, blocks: number): number[] {
  const program = new ScoreProgram(wasm, RATE, () => {});
  expect(program.take(compile(text), "beginning")).toBeNull();
  const heard: number[] = [];
  for (let block = 0; block < blocks; block++) {
    program.process();
    heard.push(...program.left);
  }
  return heard;
}

test("the callback hears what the player renders, from the first frame", () => {
  const player = new ScorePlayer();
  const text = 'stack(note("60 64 67 72").fast(4), s("bd hh"))';
  player.control.want(1);
  expect(player.send(1, 1, text)).toEqual({ type: "answer", id: 1, run: 1, refusal: null });
  expect(player.listen(400)).toEqual(alone(text, 400));
  // One when it starts, and one for every 32 blocks.
  expect(player.reportsOf("status").length).toBe(1 + Math.floor((400 + 22) / 32));
});

test("a text of the same run changes the music where it is, and one of the next run starts it", () => {
  const player = new ScorePlayer();
  player.control.want(1);
  player.send(1, 1, 'note("60*8")');
  player.listen(100);
  player.send(2, 1, 'note("67*8")');
  const changed = player.reportsOf("status").at(-1)!;
  expect(changed.snapshot.samplePosition).toBeGreaterThan(100 * BLOCK_FRAMES);
  expect(changed.frame).toBe(changed.snapshot.samplePosition);
  player.listen(100);
  player.control.want(2);
  player.send(3, 2, 'note("60*8")');
  expect(player.reportsOf("status").at(-1)).toMatchObject({ run: 2, snapshot: { samplePosition: 0, state: "Playing", mode: "pattern" } });
  // The rest of the old run lies under the first block.
  expect(player.listen(60).slice(BLOCK_FRAMES)).toEqual(alone('note("60*8")', 60).slice(BLOCK_FRAMES));
});

test("the last text is played again without being sent", () => {
  const player = new ScorePlayer();
  const text = 'note("60*8")';
  player.control.want(1);
  player.send(1, 1, 'note("48")');
  player.send(2, 1, text);
  player.listen(50);
  player.control.want(2);
  player.send(3, 2, null);
  expect(player.listen(50).slice(BLOCK_FRAMES)).toEqual(alone(text, 50).slice(BLOCK_FRAMES));
});

test("a score that is refused leaves the music as it was", () => {
  const song = (repeats: number) => `song(section("a", ${repeats}, note("60*8")), part("1", "a"))`;
  const player = new ScorePlayer();
  player.control.want(1);
  player.send(1, 1, song(8));
  const before = player.listen(100);
  expect(player.send(2, 1, song(4))).toMatchObject({ refusal: { kind: "restart-required", message: "song layout changed; restart required" } });
  expect([...before, ...player.listen(100)]).toEqual(alone(song(8), 200));
});

test("the end of a song is reported with its frame, and a note with its first one", () => {
  const player = new ScorePlayer();
  player.control.want(1);
  player.send(1, 1, 'song(bpm(960), section("a", 1, note("60 62")), part("1", "a"))');
  player.listen(300);
  const ended = player.reportsOf("status").filter(({ snapshot }) => snapshot.state === "Ended");
  const quarter = RATE * 60 / 960;
  expect(ended[0].frame).toBeGreaterThanOrEqual(4 * quarter);
  expect(ended[0].frame).toBeLessThanOrEqual(4 * quarter + BLOCK_FRAMES);
  const onsets = player.reportsOf("observations").flatMap(report => report.onsets);
  expect(onsets.map(([frame, , , , , pitch]) => [frame, pitch])).toEqual([[0, 60], [2 * quarter, 62]]);
});

test("values of signals are reported for every fourth block, and nothing unless it is asked for", () => {
  const text = 'note("60").lpf(sine.range(200, 2000))';
  const player = new ScorePlayer();
  player.control.want(1);
  player.send(1, 1, text);
  player.listen(100);
  const frames = player.reportsOf("observations").flatMap(report => report.signals).map(([frame]) => frame);
  expect(frames.length).toBeGreaterThan(20);
  expect(new Set(frames.slice(1).map((frame, i) => frame - frames[i]))).toEqual(new Set([4 * BLOCK_FRAMES]));
  const blind = new ScorePlayer(false);
  blind.control.want(1);
  blind.send(1, 1, text);
  blind.listen(100);
  expect(blind.reportsOf("observations")).toEqual([]);
});

test("the engine rests when nothing is wanted, and does nothing before the first run", () => {
  const player = new ScorePlayer();
  expect(player.engine.work()).toBe("silent");
  expect(player.reports).toEqual([]);
  player.control.want(1);
  player.send(1, 1, 'note("60")');
  expect(player.engine.work()).toBe("ahead");
  player.control.hush();
  expect(player.engine.work()).toBe("silent");
});

test("a document finds the notes that the engine plays from it", () => {
  const text = 'sound beep(pitch) { output saw(pitch) * decay(0.2); }\nlet a = note("c4 e4*2"); a.s("beep").fast(4)';
  const draft = new Draft(text);
  const player = new ScorePlayer();
  player.control.want(1);
  player.send(1, 1, draft.prepare());
  player.listen(200);
  const rows = player.reportsOf("observations").flatMap(({ onsets }) => onsets);
  const names = draft.locateOnsets(rows).map(place => place && text.slice(place.from, place.to));
  expect(new Set(names)).toEqual(new Set(["c4", "e4"]));
});
