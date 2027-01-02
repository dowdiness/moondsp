import { expect, test } from "@playwright/test";
import { sampleNotice, statusView, type StatusInput } from "../src/status-view";

const base: StatusInput = {
  state: "Playing",
  currentSource: "$: s(\"bd\")",
  acceptedVersion: [3, 2],
  draftVersion: [3, 4],
  inFlightVersions: [],
  draftStatus: "accepted",
  tempo: 96,
  samplePosition: 4800,
  mode: "pattern",
  cyclePosition: 1.256,
  parts: [], rejectedCount: 0, misses: 0,
};

test("a rejected edit during playback keeps the accepted code and offers restore", () => {
  const view = statusView({
    ...base,
    draftStatus: "invalid",
    inFlightVersions: [[3, 3], [3, 4]],
  });
  expect(view).toMatchObject({
    label: "Playing",
    playing: true,
    action: "pause",
    tone: "error",
    restoreHidden: false,
    headline: "Check your code",
    help: "Playback continues with accepted code. Check the error below.",
    helpHidden: false,
    draftVersion: "3:4",
    versions: "Accepted 3:2 · Sending 3:3, 3:4",
    timing: "",
    timingHidden: true,
    position: "Position: 1.26 cycles",
    tempo: "96 BPM",
  });
});

test("each part of a song that plays is told with its cycle, and nothing between parts", () => {
  const song = { ...base, mode: "song", cyclePosition: 13.4 } as const;
  expect(statusView({ ...song, parts: [{ id: "verse", cycle: 5 }, { id: "pad", cycle: 13 }] }))
    .toMatchObject({ position: "Position: 13.40 cycles", parts: "verse: cycle 5 · pad: cycle 13" });
  expect(statusView(song).parts).toBe("");
});

test("a draft that needs Restart is not an error and offers no restore", () => {
  expect(statusView({ ...base, draftStatus: "restart-required" })).toMatchObject({
    tone: "neutral",
    restoreHidden: true,
    headline: "Restart to apply changes",
    helpHidden: false,
    draftState: "restart-required",
  });
});

test("an empty player reads as ready with nothing accepted", () => {
  const view = statusView({
    ...base,
    state: "Empty",
    currentSource: null,
    acceptedVersion: null,
    draftStatus: "unsubmitted",
    mode: "none",
    tempo: null,
  });
  expect(view).toMatchObject({
    label: "Ready",
    playing: false,
    action: "play",
    actionLabel: "Play",
    tone: "neutral",
    restoreHidden: true,
    headline: "Not sent to audio yet",
    helpHidden: true,
    versions: "No accepted draft",
    timingHidden: true,
    tempoValue: null,
    tempo: "",
  });
  // With nothing accepted there is no earlier score to restore, even after an error.
  expect(statusView({ ...base, currentSource: null, acceptedVersion: null, draftStatus: "invalid", state: "Ready" })).toMatchObject({
    tone: "error",
    restoreHidden: true,
    help: "Fix the error below, then press Play.",
  });
  // A compiler failure is reported as one, not as a mistake in the author's code.
  expect(statusView({ ...base, draftStatus: "internal" })).toMatchObject({
    tone: "error",
    headline: "Couldn't prepare this code",
    helpHidden: false,
  });
});

test("accepted code is up to date for future notes", () => {
  expect(statusView(base)).toMatchObject({ tone: "ok", headline: "Code is up to date", timingHidden: true });
  // Dropped notes are reported, counted singly or in the plural.
  expect(statusView({ ...base, rejectedCount: 1 })).toMatchObject({
    tone: "neutral",
    timing: "1 note was dropped: a value was out of range.",
    timingHidden: false,
  });
  expect(statusView({ ...base, rejectedCount: 3 })).toMatchObject({
    timing: "3 notes were dropped: a value was out of range.",
  });
  // A fault is an error even when the latest draft was accepted, and restoring is not offered.
  expect(statusView({ ...base, state: "Fault" })).toMatchObject({
    tone: "error",
    headline: "Audio stopped",
    helpHidden: false,
    restoreHidden: true,
    action: "play",
  });
  expect(statusView({ ...base, state: "Starting", draftStatus: "unsubmitted" })).toMatchObject({
    playing: false,
    action: "pause",
    headline: "Starting audio…",
  });
});

test("sound that broke off is told, and does not count against the code", () => {
  expect(statusView({ ...base, misses: 1 })).toMatchObject({
    timing: "The sound broke off once: this computer was too slow.", timingHidden: false });
  expect(statusView({ ...base, misses: 2, rejectedCount: 1 }).timing)
    .toBe("1 note was dropped: a value was out of range. The sound broke off 2 times: this computer was too slow.");
});

test("the sample notice names what loads and what failed, and is gone when both are empty", () => {
  const none = { loading: [], failed: [], overLimit: [] };
  expect(sampleNotice(none)).toBeNull();
  expect(sampleNotice({ ...none, loading: ["piano_c2", "piano_c4"] }))
    .toEqual({ text: "Loading samples: piano_c2, piano_c4", tone: "neutral" });
  expect(sampleNotice({ ...none, loading: ["piano_c2"], failed: [{ name: "kalimba_g5", reason: "fetch /samples/vcsl/kalimba_g5.flac: 404" }],
    overLimit: [{ name: "upright_a4", limit: "memory" }] })).toEqual({
    text: "Loading samples: piano_c2 · Samples failed to load: kalimba_g5 (fetch /samples/vcsl/kalimba_g5.flac: 404), upright_a4 (over the memory limit)",
    tone: "error",
  });
});
