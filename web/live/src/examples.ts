// Functional core for Help's music: the starting sounds and the examples, each
// of which replaces the score and plays it at once. Help draws its cards and
// buttons from these lists, so each entry is written once.
import beep from "../../../examples/instruments/beep.mini?raw";
import echoes from "../../../examples/instruments/echoes.mini?raw";
import envelopeComparison from "../../../examples/envelope-comparison.mini?raw";
import extendedHarmonyStudy from "../../../examples/extended-harmony-study.mini?raw";
import five from "../../../examples/instruments/five.mini?raw";
import iterAndPly from "../../../examples/iter-and-ply.mini?raw";
import kalimbaGarden from "../../../examples/kalimba-garden.mini?raw";
import lightOrbit from "../../../examples/light-orbit.mini?raw";
import loopCycle from "../../../examples/loop-cycle.mini?raw";
import overlayGroove from "../../../examples/overlay-groove.mini?raw";
import overlayGrouping from "../../../examples/overlay-grouping.mini?raw";
import plucked from "../../../examples/instruments/plucked.mini?raw";
import restsAndGates from "../../../examples/rests-and-gates.mini?raw";
import scramble from "../../../examples/scramble.mini?raw";
import roomOfLight from "../../../examples/room-of-light.mini?raw";
import sharedRoomAfterglow from "../../../examples/shared-room-afterglow.mini?raw";
import sharedRoomComparison from "../../../examples/shared-room-comparison.mini?raw";
import sidechainPulse from "../../../examples/sidechain-pulse.mini?raw";
import slicedMbira from "../../../examples/sliced-mbira.mini?raw";
import voiceLeadingAb from "../../../examples/voice-leading-ab.mini?raw";

export type StartingSound = Readonly<{
  title: string;
  /** The card's drawing: SVG elements in a 100 × 64 box, coloured by `artClass`. */
  art: string;
  artClass: string;
  source: string;
}>;

export type Example = Readonly<{
  label: string;
  /** A sentence shown under the button. */
  note?: string;
  /** Listed under More examples rather than with the featured examples. */
  more?: true;
  source: string;
}>;

export const STARTING_SOUNDS: readonly StartingSound[] = [
  { title: "First light", artClass: "scene-art-light", art: '<circle cx="34" cy="32" r="25"/><path d="M55 7h10a25 25 0 0 1 0 50H55Z"/>',
    source: `bpm(96);

$: s("bd ~ sd ~ bd bd sd ~")
$: s("hh hh hh hh hh hh hh hh")
$: note("C4 ~ Eb4 G4 Bb4 ~ G4 Eb4").gain(0.25).lpf(1800)` },
  { title: "Offbeat", artClass: "scene-art-offbeat", art: '<path d="M8 39h23V14h23v25h23V14h15v39H8Z"/>',
    source: `bpm(112);

$: s("bd ~ ~ bd sd ~ bd ~")
$: s("~ hh ~ hh ~ hh ~ oh")
$: note("C3 ~ C3 Eb3 ~ G3 Bb3 ~").gain(0.3).lpf(1200)` },
  { title: "Slow drift", artClass: "scene-art-drift", art: '<ellipse cx="50" cy="32" rx="42" ry="23"/><ellipse cx="50" cy="32" rx="27" ry="23"/><ellipse cx="50" cy="32" rx="10" ry="23"/>',
    source: `bpm(72);

$: s("bd ~ ~ ~ sd ~ ~ ~")
$: note("C4 ~ G4 ~ Eb4 ~ Bb4 ~").gain(0.2).lpf(2400)
$: chord("Cm7 Abmaj7").slow(2).gain(0.12).lpf(900)` },
  { title: "Moonrise", artClass: "scene-art-rise", art: '<path d="M14 50a36 36 0 0 1 72 0Z"/><path d="M6 50h88"/>',
    source: `bpm(104);

$: s("bd ~ ~ bd sd ~ bd ~, hh*8")
$: note("A2 ~ A2 C3 ~ E3 G2 ~").gain(0.3).lpf(900)
$: chord("Am7 Fmaj7 Cmaj7 G").slow(4).gain(0.12).lpf(1400)
$: note("E5 ~ C5 D5 ~ B4 G4 A4").slow(2).gain(0.16).lpf(3200)` },
];

export const EXAMPLES: readonly Example[] = [
  { label: "Your own sounds: a beep and an echo", note: "The score is one line, and the two sounds stand above it. Change saw to square, or 0.3 to 0.2, while it plays.",
    source: beep },
  { label: "Five sounds: drum, tick, reed, bell and wind", note: "Each is a few lines above the score. Copy one into yours.",
    source: five },
  { label: "Plucked: a guitar and a kalimba", note: "A comb is the string of the guitar and the wooden box of the kalimba. Add .bright(0.5) or .ring(0.3) after .s(\"guitar\").",
    source: plucked },
  { label: "Sounds after a phrase: echo, sway and crunch", note: "All notes of a phrase go through them together, and their inputs move with the beat.",
    source: echoes },
  { label: "Random slots: scramble", note: ".scramble(n, p?, seed?) picks random slots (with replacement) in lockstep across bass and lead with matching (4, 0.5), while .scramble(8, 0.6).loopCycle(4) pins a scrambled hat variation.",
    source: scramble },
  { label: "Locked bars: loopCycle", note: ".loopCycle(start, cycles?) pins a degraded hat groove to cycle 3, loops two bars of bass, and locks the lead onto its second bar every 4 cycles (cycles 0, 4, 8...) with .every(4, loopCycle(1)).",
    source: loopCycle },
  { label: "Rotating ratchets: iter, ply & @n weights", note: ".iter(4) rotates the pluck each bar, .every(4, ply(2)) ratchets the percussion fill inside its step spans, and @n weights shape the bass.",
    source: iterAndPly },
  { label: "Sliced mbira: slice & loopAt", note: ".loopAt(2) fits a factory sample to two cycles while .slice() rearranges mbira and reversed kalimba.",
    source: slicedMbira },
  { label: "Sidechain pulse: duck + master glue", note: "Four-on-the-floor kick ducks bass, pad, and pluck via .duck(); master(0.35, 0.45) glues the mix. Try changing .duck(0.8) to 0 while playing.",
    source: sidechainPulse },
  { label: "Extended harmony: 9ths, slash bass & voicings", note: "Extended chord symbols, slash bass (Fmaj7/C), and explicit note-name {C3,Eb3,G3,Bb3,D4} vs. MIDI voicings.",
    source: extendedHarmonyStudy },
  { label: "Voice leading A/B: range, drop2 & top", note: "Compare parallel triads, nearest-motion and common-tone .voiceLead(), .spacing(\"drop2\"), and a fixed .top(\"D4\") guide.",
    source: voiceLeadingAb },
  { label: "Overlay groove: + layers", note: "Drums, bass, and a stereo melody loop. The final .slow(2) slows both melodies inside parentheses.",
    source: `bpm(96);\n${overlayGroove}` },
  { label: "Space in the groove: rests + gate", note: "Rests keep every step in place; gate(0.35) shortens the bass without moving its attacks.",
    source: `bpm(96);\n${restsAndGates}` },
  { label: "Moving controls: accents + filter sweep", note: "Quoted steps accent the drums; saw and sine move a held chord's filter and pan while it sounds.",
    source: `bpm(96);

$: s("bd ~ sd ~").gain("1 0.7")
$: s("hh*8").gain("0.2 0.6 0.3 0.8")
$: chord("Cm9").gain(0.3).lpf(saw.range(300, 3000), 2).pan(sine.range(-0.5, 0.5).slow(2))` },
  { label: "Carve the mix: cutoff + resonance", note: "LPF warms the chords; HPF clears lows from the lead. The second argument adds emphasis at each cutoff.",
    source: `bpm(84);
let warm = chord("Cmaj7 Fmaj7").gain(0.45).lpf(900, 2.5).hpf(60);
let air = note("G5 E5 D5 B4").gain(0.2).lpf(5000).hpf(1200, 1.4);
stack(warm, air)` },
  { label: "Kalimba Garden — recorded samples", note: "Kalimba, mbira, and piano recordings. The short reverse kalimba uses .end(0.22) to skip the quiet tail. About 2 minutes.",
    source: kalimbaGarden },
  { label: "Room of Light — pop sketch", note: "Short bass, soft chords, and a singing lead. 39 seconds.",
    source: roomOfLight },
  { label: "Shared Room Afterglow", note: "Dry low end, drifting polyrhythms, a sparse room break, and one shared tail. 60 seconds.",
    source: sharedRoomAfterglow },
  { label: "Grouping A/B: hear the parentheses", note: "20 seconds: fast hats first, then fast kick and hats. Compare kick + hats.fast(2) with (kick + hats).fast(2).", more: true,
    source: overlayGrouping },
  { label: "One note, three envelopes", note: "Same E4: short → swell → drift. 23 seconds.", more: true,
    source: envelopeComparison },
  { label: "Dry → shared room comparison", note: "Same groove dry, then drums and chords send into one room. 16 seconds.", more: true,
    source: sharedRoomComparison },
  { label: "Drifting notes — long envelopes", note: "Each note lasts 13 seconds. Try changing release(8).", more: true,
    source: `note("E4 G4 D4").slow(10.5).attack(2).hold(3).release(8)` },
  { label: "Independent entries — 3 and 4 cycles", note: "Change E4 to F4 and D5 to C5 while playing.", more: true,
    source: `let melody = note("E4 G4 A4").slow(3).gain(0.12);
let response = note("D5 A4 G4 E5").slow(4).gain(0.08);
stack(melody, response)` },
  { label: "Shared melody + live tempo", note: "Change bpm(60) to bpm(72) while playing.", more: true,
    source: `let melody = note("E4 G4 A4").slow(0.75).gain(0.12);
let beat = s("bd hh sd hh").gain(0.2);
song(
  bpm(60),
  section("opening", 3, melody),
  section("groove", 6, stack(melody, beat)),
  part("first", "opening"),
  part("second", "groove")
)` },
  { label: "Light Orbit — full song, sets BPM 120", note: "Edit motif or orbit near the top.", more: true,
    source: `bpm(120);\n${lightOrbit}` },
  { label: "Named motif + groove", more: true,
    source: `let motif = note("E4 G4 A4").slow(3);
let groove = stack(motif, s("bd").gain(0.3));
groove` },
  { label: "Cyclic rotation — .iter(4)", more: true,
    source: `s("bd ~ [cp hh] sd").iter(4)` },
  { label: "Ratchet fill every 4 cycles — .every(4, ply(2))", more: true,
    source: `s("bd ~ sd [hh hh]").every(4, ply(2))` },
  { label: "Weighted melody — @n durations + stereo delay", more: true,
    source: `note("C4@3 Eb4 G4@2 Bb4 ~").s("pluck").delay(0.35)` },
  { label: "Voice-led extended chords — .range() + .voiceLead()", more: true,
    source: `chord("Cm9 Bmaj9 Bbmaj9 Abmaj7#11").range("C3 D5").voiceLead().slow(4).s("piano_c4").room(0.4)` },
  { label: "Drop-2 chords with root bass — .spacing(\"drop2\") + .bass(\"root\")", more: true,
    source: `chord("Dm9 G13 Cmaj9 A7b13").range("C3 E5").spacing("drop2").bass("root").voiceLead("common").slow(4).s("pad").room(0.45)` },
  { label: "Tempo-fitted slices — .loopAt(2).slice(4, \"…\")", more: true,
    source: `s("piano_c4").loopAt(2).slice(4, "0 ~ [1 2] 3").room(0.3)` },
  { label: "One-shot fade-in — .fadeIn(4) + ramp filter", more: true,
    source: `note("C3 Eb3 G3 Bb3").slow(2).s("pad").fadeIn(4).lpf(ramp.range(300, 3200).slow(4))` },
  { label: "Euclidean drums in stereo — .jux(rev())", more: true,
    source: `s("bd(3,8), hh*16?, sd(2,8,2)").jux(rev())` },
  { label: "Deterministic drop probability — .degradeBy(0.3)", more: true,
    source: `s("[bd sd, hh*8]").degradeBy(0.3)` },
  { label: "Stereo canon — note(\"C4 E4 G4\").jux(rev())", more: true,
    source: `note("C4 E4 G4").jux(rev())` },
  { label: "Polyrhythmic Euclidean layers — 2 vs. 3 cycles", more: true,
    source: `$: s("bd(3,8), hh(5,16)?, sd(2,8,4)").slow(2)
$: note("C4(3,8) E4(2,8,2) G4(3,8) E4(2,8,3) C4(3,8)").slow(3)` },
];

/** The score a first visit opens with. */
export const FIRST_SCORE = STARTING_SOUNDS[0].source;
