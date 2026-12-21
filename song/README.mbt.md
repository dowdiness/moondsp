# Songs and sections

`song` places length-bounded sections on a long-form timeline. It is generic
over section content and does not depend on DSP, voices, or browser code.

## Arrange a song

`section` gives a phrase a name and a length in whole cycles, defaulting
to one. A name can be any nonempty string, including `"Verse A"` or
`"サビ"`. Mini and MoonBit use the same name to identify a section.
`arrange` places the sections in order. Each use of a section has its
own place on the timeline.

```mbt check
///|
test "an opening phrase, an answer, then the opening again" {
  let theme = @score.sequence([@score.note(60.0), @score.note(67.0)])
  let verse = @song.section("verse", theme, cycles=2)
  let answer = @song.section("answer", theme.rev())
  let song = @song.arrange([verse, answer, verse], bpm=90)
  assert_eq(song.bpm(), Some(90.0))
  assert_eq(song.duration(), @time.Rational::from_int(5))
  let last = song.occurrences()[2]
  let reprise = song.solo(last.id()).unwrap()
  assert_eq(reprise.duration(), song.duration())
  assert_eq(reprise.bpm(), song.bpm())
  assert_eq(reprise.occurrences()[0].start(), @time.Rational::from_int(3))
}
```

Pass `song` to [`@render.audio`](../render/README.mbt.md) for a recording.
Omit `bpm` to leave the tempo to the performer. Mapping the section
content with `song.map` or playing `song.repeat()` keeps the written tempo.
To hear the last verse in place, `song.solo(last.id())` silences the
other parts. It keeps the tempo, placement and full song duration,
including any silence after the chosen part. It returns `None` for an
unknown occurrence id.

Use `SongPart::at` for deliberate gaps, and `Section` for fractional
lengths, independent layers, or a local rate.

## Architecture context

In moondsp's layered design, `song` models macro-level musical structure
between pattern queries and the scheduler:

```text
[ mini ] (text notation: song(section(...), part(...)))
   ↓
[ song ] ← (sections, layers, parts, song layout)
   ↓
[ scheduler ] (event-to-voice scheduling & block quantization)
   ↓
[ voice ] / [ engine ] (voice allocation & mixing)
   ↓
[ graph ] (topology validation & compilation)
   ↓
[ dsp ] (primitives: buffers, oscillators, filters, envelopes)
```

- **Upstream consumers**: [`mini/`](../mini/) builds a `Song` from song
  notation (`parse_song`) and lowers frozen input for inspection.
  [`player/`](../player/) and [`render/`](../render/) compile songs into the unified scheduler.
- **Downstream dependencies**: [`time/`](../time/) provides `Rational`; [`pattern/`](../pattern/) provides `Pat`,
  `TimeSpan`, and `Placement`; [`identity/`](../identity/)
  provides the ids. `song` has no dependency on DSP buffers, synthesis graphs,
  or audio hardware.

## API quick reference

| Category | Types | Key operations |
|---|---|---|
| **Arrange phrases** | `Section[C]`, `Song[C]` | `section(name, music, cycles?)`, `arrange(sections)` |
| **Sections** | `Section[C]`, `SectionLayer[C]` | `Section(id~, length_cycles~, rate?, layers~)`, `SectionLayer(id~, content~)`, `layers`, `rate` |
| **Songs** | `Song[C]`, `SongPart[C]`, `SectionOccurrence[C]` | `Song(parts~)`, `SongPart(id~, section~)`, `SongPart::at(id~, start~, section~)`, `occurrences`, `solo`, `duration`, `gap_spans` |
| **Repeating a song** | `RepeatingSong[C]` | `song.repeat()` |
| **Playback entries** | `SongEntry[O]`, `SongEventOrigin` | `Song::entries`, `Song::entries_from`, `SongEntry::content`, `placement`, `origin` |
| **Errors** | `SectionBuildError`, `SongBuildError`, `NegativeStart` | `EmptyName`, `NonPositiveLength`, `EmptyLayers`, `DuplicateLayer`, `EmptySong`, `DuplicateOccurrence` |

## Sections

A `Section[C]` is one or more layers of content that play together for
`length_cycles`. Structure is generic over `C`. A song of
`PatternSnapshot[ScoreEvent, O]` layers can also list its playback entries.
`O` selects `Unit` for untracked events or `EventOrigin` for tracked ones.
For a song made from `@score.Pattern`, use
`song.entries_from(@score.Pattern::snapshot)` to inspect the entries.

`rate` is content cycles per section cycle and defaults to 1: at `2` the
layers play twice as fast inside the same length. A section must last, its
rate must be positive, and it needs at least one layer; layers are keyed by
their ids, which must differ.

## Songs

A `Song[C]` lays out `SongPart`s in the order they are written. A part
without a start begins where the parts before it end; `SongPart::at` places
it explicitly, at or after cycle 0 (`NegativeStart` otherwise), and may leave
a gap or overlap another part. A song needs a part, and its parts need
distinct occurrence ids. The arrangement lasts from cycle 0 to its latest
end. A solo retains this duration even when the last part is silent.

With `@score.Pattern` in the layers, pass the song to
[`@render.audio`](../render/README.mbt.md) or `player.compile`.
`@render.audio(song)` records it once; `@render.audio(song.repeat())` repeats
the whole arrangement, including gaps, without changing the original song.

```mbt check
///|
test "lay out parts, with a gap and an overlap" {
  let verse = section("verse", cycles(2), untracked("readme:verse", 60.0))
  let arrangement = song([
    SongPart(id=oid("verse1"), section=verse),
    at("pad", cycles(1), verse),
    at("verse2", cycles(4), verse),
  ])
  assert_eq(arrangement.duration(), cycles(6))
  assert_eq(layout(arrangement), [
    ("verse1", span(cycles(0), cycles(2))),
    ("pad", span(cycles(1), cycles(3))),
    ("verse2", span(cycles(4), cycles(6))),
  ])
  assert_eq(arrangement.gap_spans(), [span(cycles(3), cycles(4))])
}
```

## Playback entries

`entries()` lists every canonical member of each layer in song order.
`SongEntry::content()` supplies its `PlaybackEntry[ScoreEvent, O]` directly.
The other accessors describe the occurrence span, the placement from section
time to song time, and the `SongEventOrigin` identifying the occurrence,
section and layer.

A tracked entry preserves its source frame and origin. Section rate,
clipping, placement and repetition change the event and control clocks
while preserving source-local coordinates.

## Package boundary

`song` owns long-form musical structure. It relies on exact pattern time and
stable identity, but it does not schedule sample blocks or allocate voices.

- [`pattern/`](../pattern/) — patterns and exact rational time.
- [`identity/`](../identity/) — stable ids.
- [`scheduler/`](../scheduler/) — block transport and voice dispatch.
- [Live-coding cookbook](../docs/guides/live-coding-cookbook.md#build-a-song)
