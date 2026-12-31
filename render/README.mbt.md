# From a score to stereo audio

Import `"dowdiness/moondsp/render"` (plus `"dowdiness/moondsp/mini"` for Mini text, or `"dowdiness/moondsp/song"` and `"dowdiness/moondsp/score"` for MoonBit music) in `moon.pkg`. A single call gives
you a recording you can play in a host, analyze, or save as a WAV file.
The standard sound bank includes the recordings. You don't need a player,
an audio device, or a directory of samples.

## Render Mini text

```mbt check
///|
test "a piano phrase to a WAV file" {
  let audio = @render.audio(@mini.compile("note(\"C4 E4 G4\").s(\"piano_c4\")"))
  let wav = audio.wav()
  assert_eq(audio.sample_rate, 48000)
  assert_eq(audio.frames(), 96000)
  assert_eq(wav.length(), 384044)
  assert_true(audio.samples.any(sample => sample != 0.0))
}
```

`audio` reads the entire score, including tempo, effects and song layout.
A source error is available as `Compile(Source(problem))`.
`samples` is a read-only view of interleaved stereo floats in left,
right order. `wav()` returns bytes in 16-bit PCM by default. Use
`audio.wav(format=PcmI24)` for 24-bit output. See
[render-to-file](https://github.com/dowdiness/moondsp/blob/main/examples/render-to-file/README.md) for file I/O.

## Play your own recording

Give a WAV or FLAC file a name, and the pitch at which it plays unchanged. The
song has the file with it, so there is nothing else to pass on. The built-in
sounds can play in the same score.

```mbt check
///|
fn breath() -> Bytes raise {
  // Yours would be read from a file.
  @wav.encode(
    format=PcmI16,
    sample_rate=44100,
    channels=1,
    samples=Array::make(4410, 0.5),
  )
}

///|
test "a recording of your own with a drum and a piano" {
  let sounds = @palette.Catalog::standard().add_recording(
    "breath",
    breath(),
    root="A4",
  )
  let song = @mini.compile("s(\"breath bd piano_c4\")", catalog=sounds)
  assert_true(@render.audio(song).samples.any(sample => sample != 0.0))
}
```

A player takes another one while it plays:

```mbt check
///|
test "add a recording while a score plays" {
  let player = @render.player()
  player.compile(@mini.compile("s(\"bd\")")).start()
  let sounds = @palette.Catalog::standard().add_recording(
    "breath",
    breath(),
    root="A4",
  )
  player.compile(@mini.compile("s(\"bd breath\")", catalog=sounds)).replace()
  assert_true(player.state() is Playing)
}
```

A file is decoded when a score that plays it starts, or replaces another. A
broken one raises `Sample(LoadFailed(sample, cause))`. A score plays the files
that it was read with. Another one can have another file with the same name, and
the notes that sound still end with their own. The player keeps what the score
that plays needs, and frees the rest when it loads the next one.

For many recordings at once, see [the samples of a project](../sample_files/README.mbt.md).

## Write music in MoonBit

Add `"dowdiness/moondsp/score"` and `"dowdiness/moondsp/song"` to build and lower a pattern. `note` takes a
MIDI pitch, `sound` plays a drum, an instrument or a recording by name, and
`rest` holds a place in a sequence.
`sequence` divides a cycle evenly. Use `+` for layers or `stack` for an
array of them.

```mbt check
///|
test "melody over a beat" {
  let melody = @score.sequence([
    @score.note(60.0),
    @score.rest(),
    @score.note(64.0),
    @score.play(@palette.pluck, pitch=67.0),
  ])
  let beat = @score.sequence([@score.sound("bd"), @score.sound("sd")])
  assert_eq(melody.events().length(), 3)
  let audio = @render.audio(@song.from_pattern(melody + beat), bpm=100)
  assert_eq(audio.frames(), 115200)
  assert_true(audio.samples.any(sample => sample != 0.0))
}
```

Use `melody.events()` to inspect the first cycle. A rest takes up time
and leaves a gap in the notes. For a different span, pass
`melody.events(during=span)`.

`@score.sound("piano_c4", pitch=67)` plays a recording at another pitch.
Without `pitch`, a sound plays at its root pitch: the recorded pitch for a
recording, a low one for `bass`, `sub`, `acid`, `boom` and `tom`, and C4 for the
rest. An unknown name raises
`UnknownSound`. `@score.play(@palette.pluck)` plays the sound itself, which
is how to play one of your own.

```mbt check
///|
test "record a piano phrase with room reverb" {
  let piano = @score.sound("piano_c4")
  let lead = piano.gain(0.5).fast(2).room(0.3)
  let take = @render.audio(@song.from_pattern(lead + @score.sound("bd")))
  assert_true(take.samples.any(sample => sample != 0.0))
}
```

Use `fast(2)` or `slow(2)` to change the pace. For exact fractions
pass a rational such as `@time.Rational(3, 2)`. `gain` multiplies the
current level. `pan` sets the stereo position from −1 to 1. `room`,
`delay` and `duck` take an amount from 0 to 1.

## Add your own instrument

Build its voice from a [`VoicePatch`](../player/sounds.mbt) and name it. Pass
the same `sounds` wherever the score is read or played.

```mbt check
///|
fn my_sounds() -> @sound_bank.Sounds raise {
  let tick = @sound_bank.VoicePatch::build(voices=4, b => {
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.001,
      decay=0.03,
      sustain=0.0,
      release=0.01,
    )
    b.noise().shaped_by(env, level=0.4)
  })
  let reed = @sound_bank.VoicePatch::build(voices=4, b => {
    let pitch = b.param(Note, default=440.0, unit=MidiToHz)
    b
    .oscillator(pitch, waveform=Saw)
    .shaped_by(b.adsr(gate=b.gate(Gate)), level=0.2)
  })
  @presets.standard().add_instrument("tick", tick).add_instrument("reed", reed)
}

///|
test "a score with two instruments of its own" {
  let sounds = my_sounds()
  let audio = @render.audio(
    @mini.compile(
      "s(\"bd tick*2\") + note(\"C3 E3\").s(\"reed\")",
      catalog=sounds.catalog(),
    ),
    sounds~,
  )
  assert_true(audio.samples.any(sample => sample != 0.0))
  // In MoonBit, eight hits in every cycle.
  let tick = sounds.catalog().find("tick").unwrap()
  let hats = @score.play(tick).fast(8)
  assert_eq(hats.events().length(), 8)
}
```

`reed` binds `Note`, so it follows the pitch of its notes. `s("reed")` plays it
at C4, or at the `root` you give `add_instrument`. `tick` sounds the same at any
pitch, as a drum does. For a named knob that a score turns with
`.param("name", value)`, build the voice with `VoicePatch::instrument`.

## Arrange a song

`@mini.parse` and the `@score` constructors give you the same type,
`@score.Pattern`. Patterns keep their changing controls when you combine
them. For this example add `"dowdiness/moondsp/mini"`, `"dowdiness/moondsp/timeline"`,
and `"dowdiness/moondsp/song"` alongside `render` and `score`.

```mbt check
///|
test "arrange a phrase and its answer" {
  let phrase = @mini.parse("note(\"C4 E4 G4\").gain(saw)")
  let verse = @timeline.section("verse", phrase, cycles=2)
  let answer = @timeline.section(
    "answer",
    phrase.reverse() + @score.sound("bd"),
  )
  let song = @timeline.arrange([verse, answer], bpm=90)
  let audio = @render.audio(@song.from_timeline(song), sample_rate=44100)
  assert_eq(audio.frames(), 8 * 44100)
  let part = song.occurrences()[1]
  let solo = song.solo(part.id).unwrap()
  let answer_only = @render.audio(@song.from_timeline(solo), sample_rate=44100)
  assert_eq(answer_only.frames(), audio.frames())
  assert_true(answer_only.samples[:2 * 5 * 44100].all(x => x == 0))
}
```

`song.solo(part.id)` plays only that occurrence at its original time,
keeping the tempo and full length so recordings line up. It returns `None`
for an id absent from the song.

For a complete piece written in MoonBit, try the
[piano and kalimba example](https://github.com/dowdiness/moondsp/blob/main/examples/compose/main.mbt).
From the repository root, run `moon run examples/compose --target native --release`.
Open `phrase.wav` to hear the four sections. An optional argument after
`--` sets the output path.

To read a finite arrangement from Mini, pass `@song.from_timeline(@mini.parse_song(text))`
to `audio`. The written tempo stays with the song. Set `bpm` when
rendering to try another tempo. Use `@render.audio(@mini.compile(text))` for a full score
with a master mix or playback directives.

```mbt check
///|
test "try a song at a different tempo" {
  let song = @mini.parse_song(
    "bpm(60); song(section(\"a\",1,note(\"C4 G4\")),part(\"1\",\"a\"))",
  )
  assert_eq(@render.audio(@song.from_timeline(song)).frames(), 192000)
  assert_eq(@render.audio(@song.from_timeline(song), bpm=120).frames(), 96000)
}
```

## Choose the length

Both functions render one cycle of a pattern or one pass of a song,
including gaps, even for `song.repeat()`. One cycle is four beats,
two seconds at the default 120 BPM. Use `length` to select the phrase.
A repeating song starts another pass if there is time left.

| To record | Pass |
|---|---|
| Two cycles at the score's tempo | `length=Cycles(2)` |
| A second and a half at any tempo | `length=Seconds(1.5)` |
| Exactly 128 stereo frames | `length=Frames(128)` |

```mbt check
///|
test "preview a slower phrase" {
  let phrase = @mini.parse("note(\"C4 G4\").slow(2)")
  let full = @render.audio(@song.from_pattern(phrase), length=Cycles(2))
  let preview = @render.audio(@song.from_pattern(phrase), length=Seconds(1.5))
  assert_eq(full.frames(), 192000)
  assert_eq(preview.frames(), 72000)
  assert_eq(preview.samples, full.samples[:144000])
}
```

## Choose what happens after the phrase

For a one-shot sample, let the last notes ring without picking up the
next downbeat. Use the same `ending` with Mini and MoonBit music.

```mbt check
///|
test "keep the last chord of a sample" {
  let text = "chord(\"Dm7 G7\").s(\"piano_c4\").room(0.3)"
  let ending = @render.LetRing(Seconds(2))
  let sample = @render.audio(@mini.compile(text), ending~)
  let loop_audio = @render.audio(@song.from_pattern(@mini.parse(text)))
  assert_eq(loop_audio.frames(), 96000)
  assert_eq(sample.frames(), 192000)
  assert_true(sample.samples[:192000] == loop_audio.samples)
}
```

| Goal | Pass | What the extra time contains |
|---|---|---|
| Fit the grid | Omit `ending` or use `ending=Cut` | No extra frames |
| Export a sample | `ending=LetRing(Seconds(2))` | Sounding notes, releases, room and delay |
| Hear a transition | `ending=KeepPlaying(Seconds(2))` | The continuing score, including new notes |

`LetRing` keeps each note's gate and modulation. A kick on the first
extra frame cannot start or duck other notes. `KeepPlaying` follows
the score's repeat setting, so a finite song can decay naturally with
either ending. Both record the exact extra length, even through silence.
There is no automatic fade or loop smoothing.

Use `Cycles(1)` to keep a cycle of echoes or `Frames(24000)` for an
exact number of extra frames. Two consecutive cycle lengths share the
same clock, so their sum lands on the same frame as one longer length.
Seconds round to the nearest frame at the recording rate.

## Work with the sound while it is made

To measure a recording, show its progress or stream it, play a cue yourself.
`until` is the frame from which on no note starts. What sounds then rings
out, so keep reading for as long as you want to hear it.

```mbt check
///|
test "make a phrase and its tail one block at a time" {
  let song = @mini.compile("bpm(120); chord(\"Dm7 G7\").s(\"piano_c4\")")
  let (phrase, tail) = (96000, 48000)
  let player = @render.player()
  player.compile(song).start(until=phrase.to_int64())
  let samples = FixedArray::make((phrase + tail) * 2, 0.0F)
  for at = 0; at < phrase + tail; {
    let size = (phrase + tail - at).min(player.block_size())
    if player.process(up_to=size) is Some(reason) {
      fail("\{reason}")
    }
    // Measure or send this block here.
    let block = player.output()
    block.interleave(into=samples, at~)
    continue at + block.length()
  }
  assert_true(player.state() is Ended)
  assert_eq(player.rejected_notes(), 0)
  let whole = @render.audio(song, ending=LetRing(Seconds(1)))
  assert_true(samples[:] == whole.samples)
}
```

`rejected_notes` counts notes that found no free voice. `audio` raises
`RejectedNotes` for them. Without `until` the score plays on, as `KeepPlaying`
does.

## Recording limits

Both entry points query only the interval that can start notes. A phrase can take
more than 1,024 cycles to repeat, even for a one-second preview. Recordings
can include more than 128 song parts. Repeating songs can cross several
passes in one audio block. Each pass must last at least one sample frame.
Mini checks the structure of the whole score, including for a zero-length
take. It measures the work of playing the parts reached before new notes stop.
A dense verse after the cut cannot exhaust the intro's playback budget.

Each call creates independent voices and effects. The default rate is
48,000 Hz. It can be up to 384,000 Hz.
The result must fit in memory and in one array of at most 1,073,741,823
stereo frames including the ending. An invalid duration in frames, seconds
or cycles reports `InvalidLength(length)` for the phrase or
`InvalidEnding(ending)` for the extra time. `TooLong` means the default
duration or the sum of two valid lengths exceeds the limit.
Catch `RenderError` and format it with `"\{error}"` or `Show::to_string(error)` for a
diagnostic. A `Sample(LoadFailed(sample, cause))` retains the original
error from the decoder. `wav()` can also raise a codec error.

A rest is valid audio. If the bank cannot play a requested note,
`audio` raises `RejectedNotes(count)` after recording the
requested interval. The count includes every refused note, even when
other notes played or the song ended on the last frame.

## Capture a running performance

`capture` and `capture_with_blocks` take only a length. A note at the
cut stays with the next take, ready to play when you continue.

Use `@render.player()` to keep the same instruments and waveforms across
cues. Import just `"dowdiness/moondsp/render"` for this example. Compile,
start and replace cues outside the audio callback. Starting a cue or
putting it in place with `replace()` loads its missing recordings. Later
cues reuse them. A solo can start without loading the rest of the mix.
A replacement that requires a restart makes no waveform requests.

```mbt check
///|
test "capture continues from the next frame" {
  let player = @render.player()
  let cue = player.compile(@mini.compile("note(\"C4 E4 G4\").s(\"piano_c4\")"))
  cue.start()
  let first = @render.capture(player, Frames(257))
  let next = @render.capture(player, Frames(257))
  assert_eq(first.frames() + next.frames(), 514)
  assert_eq(player.sample_position(), 514.0)
  assert_true(next.samples.any(v => v != 0.0))
}
```

`capture` also accepts a [player you built](../player/README.mbt.md).
It keeps the current gain, voices and effects. Use `Seconds(1.5)` or
`Cycles(2)` to record at the player's current tempo. Consecutive calls
join without gaps, even inside a block. At 122 BPM and 48,000 Hz, two
one-cycle captures have 94,427 and 94,426 frames. Together they match
one two-cycle recording sample for sample. A positive read in frames or
seconds starts the next cycle count at the resulting sample. Call
`cue.start()` again to rewind.
For a host with a specific format, use
`@render.player(sample_rate=44100, block_size=256)`.

`capture` reports `CaptureError::RejectedNotes(count)` for refusals in
this take only. The player has consumed the whole take when you receive
this error. `player.rejected_notes()` still reports the total since the
performance began.

`capture_with_blocks` runs an async host callback after each copied
block. Keep the player exclusive during capture. If the host raises an
error, the player stays at the end of the last copied block. Keep recording
and WAV encoding outside the audio callback.
For block-by-block MoonBit playback with custom routing, see the
[scheduler](../scheduler/README.mbt.md).
