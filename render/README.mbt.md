# From a score to stereo audio

Import `"dowdiness/moondsp/render"` in `moon.pkg`. A single call gives
you a recording you can play in a host, analyze, or save as a WAV file.
The standard sound bank includes the recordings. You don't need a player,
an audio device, or a directory of samples.

## Render Mini text

```mbt check
///|
test "a piano phrase to a WAV file" {
  let audio = @render.mini("note(\"C4 E4 G4\").s(\"piano_c4\")")
  let wav = audio.wav()
  assert_eq(audio.sample_rate(), 48000)
  assert_eq(audio.frames(), 96000)
  assert_eq(wav.length(), 384044)
  assert_true(audio.samples().any(sample => sample != 0.0))
}
```

`mini` reads the entire score, including tempo, effects and song layout.
A source error is available as `InvalidSource(problem)`.
`samples()` is a read-only view of interleaved stereo floats in left,
right order. `wav()` returns bytes in 16-bit PCM by default. Use
`audio.wav(format=PcmI24)` for 24-bit output. See
[render-to-file](../examples/render-to-file/README.md) for file I/O.

## Write music in MoonBit

Add `"dowdiness/moondsp/score"` to build a pattern. A note uses a MIDI
pitch, `hit` plays a drum and `rest` holds a place in a sequence.
`sequence` divides a cycle evenly. Use `+` for layers or `stack` for an
array of them.

```mbt check
///|
test "melody over a beat" {
  let melody = @score.sequence([
    @score.note(60.0),
    @score.rest(),
    @score.note(64.0),
    @score.note(67.0, instrument=Pluck),
  ])
  let beat = @score.sequence([@score.hit(Bd), @score.hit(Sd)])
  assert_eq(melody.events().length(), 3)
  let audio = @render.music(melody + beat, bpm=100)
  assert_eq(audio.frames(), 115200)
  assert_true(audio.samples().any(sample => sample != 0.0))
}
```

Use `melody.events()` to inspect the first cycle. A rest takes up time
and leaves a gap in the notes. For a different span, pass
`melody.events(during=span)`.

`@score.sample("piano_c4", pitch=60)` plays a recording by name.
Omit `pitch` to use its root pitch, or pass a sample from your own
catalog to use with a custom renderer. An unknown standard name raises
`UnknownSample`.

```mbt check
///|
test "record a piano phrase with room reverb" {
  let piano = @score.sample("piano_c4", pitch=60)
  let lead = piano.gain(0.5).fast(2).room(0.3)
  let take = @render.music(lead + @score.hit(Bd))
  assert_true(take.samples().any(sample => sample != 0.0))
}
```

Use `fast(2)` or `slow(2)` to change the pace. For exact fractions
pass a rational such as `@time.Rational(3, 2)`. `gain` multiplies the
current level. `pan` sets the stereo position from −1 to 1. `room`,
`delay` and `duck` take an amount from 0 to 1.

## Arrange a song

`@mini.parse` and the `@score` constructors give you the same type,
`@score.Pattern`. Patterns keep their changing controls when you combine
them. For this example add `"dowdiness/moondsp/mini"` and
`"dowdiness/moondsp/song"` alongside `render` and `score`.

```mbt check
///|
test "arrange a phrase and its answer" {
  let phrase = @mini.parse("note(\"C4 E4 G4\").gain(saw)")
  let verse = @song.section("verse", phrase, cycles=2)
  let answer = @song.section("answer", phrase.rev() + @score.hit(Bd))
  let song = @song.arrange([verse, answer], bpm=90)
  let audio = @render.music(song, sample_rate=44100)
  assert_eq(audio.frames(), 8 * 44100)
  let part = song.occurrences()[1]
  let solo = song.solo(part.id()).unwrap()
  let answer_only = @render.music(solo, sample_rate=44100)
  assert_eq(answer_only.frames(), audio.frames())
  assert_true(answer_only.samples()[:2 * 5 * 44100].all(x => x == 0))
}
```

`song.solo(part.id())` plays only that occurrence at its original time,
keeping the tempo and full length so recordings line up. It returns `None`
for an id absent from the song.

For a complete piece written in MoonBit, try the
[piano and kalimba example](../examples/compose/main.mbt).
From the repository root, run `NEW_MOON_MOD=0 moon run examples/compose --target native --release`.
Open `phrase.wav` to hear the four sections. An optional argument after
`--` sets the output path.

To read a finite arrangement from Mini, pass `@mini.parse_song(text)`
directly to `music`. The written tempo stays with the song. Set `bpm` when
rendering to try another tempo. Use `@render.mini(text)` for a full score
with a master mix or playback directives.

```mbt check
///|
test "try a song at a different tempo" {
  let song = @mini.parse_song(
    "bpm(60); song(section(\"a\",1,note(\"C4 G4\")),part(\"1\",\"a\"))",
  )
  assert_eq(@render.music(song).frames(), 192000)
  assert_eq(@render.music(song, bpm=120).frames(), 96000)
}
```

## Choose the length

Both functions render one cycle of a pattern or one pass of a song,
including gaps, even for `song.repeat()`. One cycle is four beats,
two seconds at the default 120 BPM. Use `length` to hear a longer
phrase, make a preview or leave time for a finite song's release.
A repeating song will start another pass if there is time left.

| To record | Pass |
|---|---|
| Two cycles at the score's tempo | `length=Cycles(2)` |
| A second and a half at any tempo | `length=Seconds(1.5)` |
| Exactly 128 stereo frames | `length=Frames(128)` |

```mbt check
///|
test "preview a slower phrase" {
  let phrase = @mini.parse("note(\"C4 G4\").slow(2)")
  let full = @render.music(phrase, length=Cycles(2))
  let preview = @render.music(phrase, length=Seconds(1.5))
  assert_eq(full.frames(), 192000)
  assert_eq(preview.frames(), 72000)
  assert_eq(preview.samples(), full.samples()[:144000])
}
```

Both entry points query only the requested interval. A phrase can take
more than 1,024 cycles to repeat, even for a one-second preview. Recordings
can include more than 128 song parts. Repeating songs can cross several
passes in one audio block. Each pass must last at least one sample frame.
Mini checks the structure of the whole score, including for a zero-length
take. It measures the work of playing the parts reached by the recording.
A dense verse after the cut cannot exhaust the intro's playback budget.

Each call creates independent voices and effects. The default rate is
48,000 Hz. The standard patches support 36,001 through 384,000 Hz.
The result must fit in memory and in one array of at most 1,073,741,823
stereo frames. Catch `RenderError` and call `error.message()` for a
diagnostic. A `Sample(LoadFailed(sample, cause))` retains the original
error from the decoder or the sample store. `wav()` can also raise a codec error.

A rest is valid audio. If the bank cannot play a requested note, both
`mini` and `music` raise `RejectedNotes(count)` after recording the
requested interval. The count includes every refused note, even when
other notes played or the song ended on the last frame.
