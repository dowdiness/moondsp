# Live-coding cookbook

Build a beat, add notes, and turn the loop into a song. All examples work in
the moondsp browser editor. See the
[Mini notation reference](../mini-notation.md) for the full syntax.

## Start the editor

```bash
cd web/live
npm ci
npm run dev
```

Open <http://localhost:5180> and press **Play**. If the port is busy, Vite
prints another URL.

To try an example below, replace the whole score in the editor. The same
editor accepts a single pattern, multiple `$:` layers, or a `song(...)`
arrangement; there is no mode selector. **Show help** opens starter scores
and built-in examples.

After replacing the score, press **Restart** to apply the new example and
play it from the beginning. **Play** resumes paused playback; it does not
apply a structural change that requires Restart.

Click inside a plain `s(...)` or `note(...)` sequence to show its step
controls. Text and controls edit the same score, and **Undo** applies to
both. **Download** saves the score as a plain-text `.mini` file.

One cycle is one bar of four beats. At the default 120 BPM, a cycle lasts two
seconds, so `s("bd hh sd hh")` plays quarter notes without `.slow(4)`.

> `.gain()`, `.pan()`, `.room()`, `.delay()`, `.duck()`, `.lpf(hz, resonance?)`,
> `.hpf(hz, resonance?)`, `.attack()`, `.decay()`, `.sustain()`, `.hold()`,
> `.release()`, and `.gate()` apply uniformly to all voices—notes, chords,
> samples, and drums alike. Each optional resonance value controls that
> filter's Q.

## Make a beat

One kick per cycle:

```mini
s("bd")
```

Four kicks per cycle:

```mini
s("bd*4")
```

A simple drum pattern:

```mini
s("bd hh sd hh")
```

Available drums:

| Name | Sound |
|---|---|
| `bd` | kick |
| `sd` | snare |
| `cp` | clap |
| `hh` | closed hi-hat |
| `oh` | open hi-hat |

Square brackets split one step into smaller steps:

```mini
s("bd sd [hh hh] sd")
```

A comma plays patterns together:

```mini
s("bd sd, hh*8")
```

`?` gives an event a 50% chance to play:

```mini
s("bd sd, hh*8?")
```

Use `.degradeBy(p)` for another drop rate:

```mini
s("bd sd, hh*8").degradeBy(0.2)
```

## Change the speed

```mini
s("bd hh sd hh").fast(2)
```

```mini
s("bd hh sd hh").slow(2)
```

Inside the quotes, `*n` repeats one item and `/n` stretches one item:

```mini
s("bd*4 sd/2")
```

Steps in `<...>` take turns, one per cycle:

```mini
chord("<C Am F G7>").s("pad") + s("bd <sd cp>")
```

Apply a change every few cycles:

```mini
s("bd*4").every(3, fast(2))
```

```mini
s("bd hh sd hh").every(4, rev())
```

Use `.rev()` to reverse every cycle:

```mini
s("bd hh sd hh").rev()
```

## Make a Euclidean rhythm

`sound(k,n)` spreads `k` hits across `n` steps:

```mini
s("bd(3,8)")
```

A third number rotates the rhythm:

```mini
s("sd(2,8,2)")
```

Combine several rhythms:

```mini
s("bd(3,8), hh(5,8), sd(2,8,2)")
```

For longer independent cycles, name each layer:

```mini
let three = s("bd(3,8)").slow(3);
let five = s("hh(5,8)").slow(5);
three + five
```

The two layers keep their own clocks.

## Add notes and chords

`note()` accepts note names or MIDI numbers:

```mini
note("C4 E4 G4 C5")
```

```mini
note("60 64 67 72")
```

`chord()` accepts common chord names:

```mini
chord("C Am F G7")
```

Layer drums, bass, and chords with `+`:

```mini
let drums = s("bd hh sd hh");
let bass = note("C2 C2 A1 G1");
let chords = chord("C Am F G7");
drums + bass + chords
```

`+` is the short form of `stack(drums, bass, chords)`.

Method calls bind before `+`:

```mini
s("bd") + s("hh").fast(2)
```

This speeds up only the hi-hat. Add parentheses to speed up both layers:

```mini
(s("bd") + s("hh")).fast(2)
```

Hear the difference in
[`overlay-grouping.mini`](../../examples/overlay-grouping.mini).

## Use separate tracks

Write each top-level layer on its own line (optionally prefixed with `$:`) to
play several patterns together:

```mini
bpm(96);

$: s("bd ~ sd ~")
$: s("hh hh hh hh hh hh hh hh")
$: note("C3 ~ Eb3 ~ G3 ~ Bb3 ~").gain(0.25)
```

Top-level pattern lines separated by newlines overlay automatically, matching
`$:` lines, `+`, and `stack(...)`. Expressions on the same line still require
`+` or `stack(...)`.

Set tempo with `bpm(number);` before the patterns. BPM counts beats, with four
beats per cycle. Without an explicit tempo, a score uses 120 BPM.

## Shape the sound

Envelope times are seconds. They do not change with tempo.

```mini
note("E4 G4 D4")
  .slow(10.5)
  .attack(2)
  .hold(3)
  .release(8)
```

Pan from left (`-1`) to right (`1`):

```mini
let melody = note("E4 G4 A4 C5");
melody.pan(-0.45) + melody.rev().pan(0.45)
```

`.jux(f)` puts the original on the left and a changed copy on the right:

```mini
note("C4 E4 G4").jux(rev())
```

Send sound to the shared room reverb. `0` is dry and `1` is the largest send:

```mini
let drums = s("bd sd hh sd").room(0.2);
let chords = chord("Cmaj9 Am7 Fmaj9 G6").slow(2).room(0.7);
drums + chords
```

Compare dry and wet versions in
[`shared-room-comparison.mini`](../../examples/shared-room-comparison.mini).

## Write your own sound

A sound stands above the score, which plays it by name. `pitch` is that of the
note, and `open` is a method in the score:

```mini
sound beep(pitch, open = 2000) {
  output 0.4 * saw(pitch).lpf(open) * decay(0.4);
}

note("a4 ~ e5 a5").s("beep").open("500 4000")
```

While it plays, change `saw` to `square`, or `decay(0.4)` to `decay(0.1)`. The
next note has the change, and the beat goes on.

A sound with an input `signal` stands after a phrase. All its notes go through it
together, so this is one echo for the whole phrase:

```mini
sound echo(signal, time) {
  output signal + 0.6 * self.ago(time).lpf(1500);
}

note("e5 ~ b5 g5 ~ ~ ~ ~").s("pluck").echo("0.3 0.15")
```

[`five.mini`](../../examples/instruments/five.mini),
[`echoes.mini`](../../examples/instruments/echoes.mini),
[`plucked.mini`](../../examples/instruments/plucked.mini) and
[`loudness.mini`](../../examples/instruments/loudness.mini) have more to copy from, and
[Sound notation](../sound-notation.md) has all of it.

## Build a song

Replace the whole editor score with this arrangement; no mode switch is needed:

```mini-song
let beat = s("bd hh sd hh");
let bass = note("C2 C2 A1 G1");
let chords = chord("C Am F G7");
let lead = note("E4 G4 A4 G4").jux(rev());

song(
  bpm(96),
  section("intro", 2, chords),
  section("groove", 4, beat + bass + chords),
  section("full", 4, beat + bass + chords + lead),
  part("intro-1", "intro"),
  part("groove-1", "groove"),
  part("full-1", "full")
)
```

`section(name, cycles, pattern)` defines music. `part(id, section)` places each
section in order. Keep every part ID unique.

Patterns loop, but this song ends after its final part. To repeat the song,
append `.repeat()` to the closing `song(...)` call, so the last line becomes
`).repeat()`.

For a larger song, read
[`light-orbit.mini`](../../examples/light-orbit.mini).

## Edit while playing

- Edits start when the changed phrase next begins.
- Different layers can change at different times.
- Invalid code leaves the last working version playing.
- Tempo changes work while playing.
- Envelope times stay in seconds when tempo changes.
- Press **Pause** to freeze playback, then **Play** to resume.
- If a structural edit requires a restart, press **Restart** to apply the
  current editor score and play it from the beginning. Pause/Play alone does
  not apply a structure that was rejected as requiring Restart.

See the [browser playback contract](../technical-reference.md#browser-player-ownership-and-source-updates)
for Update, Play, Pause, and Restart behavior.

## More examples

- [`extended-harmony-study.mini`](../../examples/extended-harmony-study.mini) —
  extended chords, slash bass, and explicit note-name vs. MIDI voicings.
- [`voice-leading-ab.mini`](../../examples/voice-leading-ab.mini) — `.range()`,
  `.spacing("drop2")`, `.top()`, and deterministic `.voiceLead()`.
- [`iter-and-ply.mini`](../../examples/iter-and-ply.mini) — cyclic rotation
  (`.iter`), event ratchets (`.ply`), `@n` duration weights, and voiced chords.
- [`sliced-mbira.mini`](../../examples/sliced-mbira.mini) — `.slice()` and
  `.loopAt()` on factory samples with `.iter()` and `.ply()`.
- [`sidechain-pulse.mini`](../../examples/sidechain-pulse.mini) — kick-triggered
  `.duck()` sidechain and top-level `master()` bus glue.
- [`overlay-groove.mini`](../../examples/overlay-groove.mini) — drums, bass,
  melody, pan, and envelopes.
- [`room-of-light.mini`](../../examples/room-of-light.mini) — a short song.
- [`shared-room-afterglow.mini`](../../examples/shared-room-afterglow.mini) —
  a longer song with shared reverb.
- [`kalimba-garden.mini`](../../examples/kalimba-garden.mini) — a song on the
  recorded samples: kalimba, mbira, and piano, with `begin`, `end`, and
  `speed`.
