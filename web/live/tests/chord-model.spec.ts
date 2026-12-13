import { expect, test } from "@playwright/test";
import { DEFAULT_CHORD, DEFAULT_CHORD_TONES, chordParts, chordPitches, freePitchNear, spellChord } from "../src/chord-model";

test("lowering a chord third spells the exact minor chord", () => {
  expect(chordPitches("C")).toEqual([60, 64, 67]);
  expect(spellChord([60, 63, 67], "C")).toBe("Cm");
});


test("explicit pitch atoms compile exactly and malformed atoms are rejected", () => {
  expect(chordPitches("{60,63,67}")).toEqual([60, 63, 67]);
  for (const atom of ["{}", "{60, 63}", "{60,60}", "{67,60}", "{128}"]) {
    expect(chordPitches(atom), atom).toBeNull();
  }
});
test("unmatched inversions and spreads remain explicit pitch sets", () => {
  expect(spellChord([64, 67, 72], "C")).toBe("{64,67,72}");
  expect(spellChord([60, 67, 76], "C")).toBe("{60,67,76}");
});

test("no-op edits retain the original quality alias and spelling", () => {
  const pitches = chordPitches("Dbmin73");
  expect(pitches).not.toBeNull();
  expect(spellChord(pitches!, "Dbmin73")).toBe("Dbmin73");
});

test("whole-chord transposition preserves a quality alias and prefers original flats", () => {
  const pitches = chordPitches("Dbmin73");
  expect(pitches).not.toBeNull();
  expect(spellChord(pitches!.map(pitch => pitch + 2), "Dbmin73")).toBe("Ebmin73");
  expect(spellChord([63, 66, 70, 73], "Dbmin704")).toBe("Ebmin74");
});

test("register spelling includes octave zero and the upper MIDI boundary", () => {
  expect(spellChord([12, 16, 19], "C4")).toBe("C0");
  expect(spellChord([120, 124, 127], "C4")).toBe("C09");
  expect(spellChord([0, 4, 7], "C4")).toBe("{0,4,7}");
  expect(spellChord([0], "C4")).toBe("{0}");
  expect(spellChord([127], "C4")).toBe("{127}");
});

test("removing the final chord tone yields a rest", () => {
  expect(spellChord([], "C")).toBe("~");
  expect(chordPitches("~")).toEqual([]);
});

test("invalid and duplicate edited pitches are rejected", () => {
  for (const pitches of [[-1], [128], [60.5], [60, 60]]) {
    expect(() => spellChord(pitches, "C")).toThrow(RangeError);
  }
});

test("explicit pitch atoms do not expose named-chord parts", () => {
  expect(chordParts("{60,63,67}")).toBeNull();
});

test("the default chord's tones are the tones it compiles to, and a new tone starts at its root", () => {
  expect(chordPitches(DEFAULT_CHORD)).toEqual(DEFAULT_CHORD_TONES);
  expect(freePitchNear(DEFAULT_CHORD_TONES[0], [])).toBe(60);
  // An occupied anchor gives way above before below.
  expect(freePitchNear(64, [60, 64, 65])).toBe(63);
  expect(freePitchNear(64, [64])).toBe(65);
});

test("extended, modified, slash, and named-pitch chords project exact pitches and preserve source on no-op", () => {
  expect(chordPitches("Abmaj7#11")).toEqual([68, 72, 75, 79, 86]);
  expect(chordPitches("G7b9#5")).toEqual([67, 71, 75, 77, 80]);
  expect(chordPitches("CmMaj9")).toEqual([60, 63, 67, 71, 74]);
  expect(chordPitches("Cm6add9")).toEqual([60, 63, 67, 69, 74]);
  expect(chordPitches("Cmaj7no5")).toEqual([60, 64, 71]);
  expect(chordPitches("Fmaj7/C")).toEqual([60, 65, 69, 72, 76]);
  expect(chordPitches("Dbmaj7/C")).toEqual([60, 61, 65, 68, 72]);
  expect(chordPitches("{C3,Eb3,G3,Bb3,D4}")).toEqual([48, 51, 55, 58, 62]);
  expect(chordPitches("{C3,Eb3,G3,Bb3,D4}")).toEqual(chordPitches("{48,51,55,58,62}"));

  // Modified, slash, and named-pitch atoms disable the simple Root/Type selects
  // rather than coercing them into a basic triad/seventh spelling.
  for (const atom of ["Abmaj7#11", "G7b9#5", "Cm6add9", "Cmaj7no5", "Fmaj7/C", "{C3,Eb3,G3,Bb3,D4}"]) {
    expect(chordParts(atom), atom).toBeNull();
    const pitches = chordPitches(atom);
    expect(pitches, atom).not.toBeNull();
    expect(spellChord(pitches!, atom), atom).toBe(atom);
  }

  // New base extended qualities expose Root/Type parts cleanly.
  expect(chordParts("CmMaj9")).toEqual({ root: "C", quality: "mMaj9", octave: "" });
  expect(chordParts("Cm11")).toEqual({ root: "C", quality: "m11", octave: "" });
  expect(chordParts("F13")).toEqual({ root: "F", quality: "13", octave: "" });
  expect(chordParts("Cmaj13")).toEqual({ root: "C", quality: "maj13", octave: "" });
});
