# Playing a score

Use [`@render.player()`](../render/README.mbt.md#capture-a-running-performance)
for the standard voices and bundled recordings. Starting or replacing a cue
loads any missing waveforms for that selection. For a recording in one call,
use [`@render.audio(song)`](../render/README.mbt.md).

A `Player` owns the clock, voice pools and stereo output for one performance.
Create it once for the host's sample rate and block size. Pass
[`@presets.standard()`](../presets/) for the browser's instruments,
[add your own](../render/README.mbt.md#add-your-own-instrument) to them, or
provide a whole `Sounds`.

```mbt check
///|
pub fn start_loop(sounds : @sound_bank.Sounds) -> @player.Player raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let player = @player.Player(ctx, sounds)
  let cue = player.compile(@mini.compile("bpm(120); note(\"C4 E4 G4\")"))
  cue.start()
  player
}

///|
pub fn next_block(
  player : @player.Player,
  write : (@moondsp.StereoView) -> Unit,
) -> @player.FaultReason? {
  let fault = player.process()
  if fault is None {
    write(player.output())
  }
  fault
}
```

Compile text directly, or pass the `PlaybackInput` from an editor's
`Draft` to keep the source identities. Compile outside the audio callback.
A `CompileError` leaves the current performance intact. The resulting
`Cue` belongs to the player. Use `cue.start()` to play from zero or
`cue.replace()` to continue at the next unrendered sample. A different
arrangement can require a restart. If the current performance cannot
continue, `replace()` reports the reason before calling the sample loader.

Use `cue.start_at(frame)` to hear a range with its preceding notes and
effects. It returns how many frames were played before the requested one.
It skips the earlier history where the bounds of its song show that nothing of it
is heard any more.

## Changing sounds while they play

`player.compile(score, sounds~)` makes a cue that brings its own sounds: those that
the player was made with, and more of them. `replace()` then changes the score and the
sounds at the same sample. A note that has started is played to its end as it was, with
the sound and the signals that it started with. Each later note has the new sound.

A sound is known by its name. It may move, change its inputs or go away while its
notes ring out. If it is the same as before, nothing is built again. Up to 64 sounds
that the text does not have any more ring out at a time. If there are more, the notes of
the oldest end at once.

`@instrument.read` gives both parts for a text with sounds of its own:

```mbt nocheck
let { score, sounds, .. } = @instrument.read(text, @presets.standard())
player.compile(score, sounds~).replace()
```

A cue without `sounds` plays with those of the player alone. One whose sounds lack any of
these, or have another sampler, is refused as `IncompatibleCatalog`, and one with a sound
that makes no voices as `UnplayableSound`.

A sound after a phrase, such as `.echo(0.3)`, goes on with what is on its way in it if
the score comes from an edited `@mini.Draft`, nobody touched the call, and its sound and
what it plays into are the same. The notes before it and the level after it may change.
Otherwise it gets no new notes and rings out by its old score, beside the new one. A
score that is read anew, from a `String`, has new effects only. Up to 64 of
them ring out at a time. If there are more, the oldest fades out in 50 ms.

## Choosing the samples to load

`cue.score().info` describes the score. `cue.samples()` lists the waveforms it
can use.

In `note("C4").s("ping piano_c4")`, each note starts on `ping`. The
piano slot is never heard. Put two notes in the cycle with
`note("C4 E4").s("ping piano_c4")` and the cue needs both samples.
If a pattern varies across passes or the choices cannot be narrowed
within the analysis budget, the player keeps the possible waveforms
available for later notes.

```mbt check
///|
pub fn play_keys(player : @player.Player) -> Unit raise {
  let cue = player.compile(
    @mini.compile(
      (
        #|let keys = note("C4 E4").s("piano_c4");
        #|keys.s("ping")
      ),
    ),
  )
  assert_eq(cue.samples().map(sample => sample.sound.name()), ["ping"])
  cue.start()
}
```

`@player.Player` asks for a waveform when a cue that plays it starts or replaces
another. Give it a function that returns one at the rate of the player:

```mbt check
///|
pub fn player_with(
  sounds : @sound_bank.Sounds,
  recordings : Map[String, @moondsp.Pcm],
) -> @player.Player raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
    samples=@player.sample_store(),
  )
  @player.Player(
    ctx,
    sounds,
    samples=Loaded(sample => recordings.get(sample.sound.name())),
  )
}
```

`sample.waveform` says what it is: generated, bundled, a file, or external, which only
the host knows. The function can raise an error of its own. Call `start` and `replace`
outside the audio callback, as they call it. The player alone writes to its store. Without
`sample_store()`, making the player raises `NoSampleStore`. It
knows a waveform by the name, the root and the file of its sample.

A host that gets its samples later passes `samples=Host(catalog)`, with a catalog or a
`CatalogBuffer`. It writes each one to the store entry with the number
`sample.sound.slot`, also while a score plays. Until then its notes are silent.

| Failure at start or replacement | What to check |
|---|---|
| `Sample(Missing(sample))` | The function returned `None`, or there is no function. |
| `Sample(LoadFailed(sample, cause))` | `cause` is what the function raised. |
| `Sample(Refused(sample, error))` | The waveform is empty, not finite, or more than the store can hold. |
| `PlaybackChanged` | The function selected a cue, changed the transport state or tempo, or advanced the clock. The newer action stays in effect. |

If it fails, what plays goes on. `process()`, `play()` and `pause()` never load.

## Processing audio

Call `process()` once per block, or `process(up_to=64)` to stop after
at most 64 frames. Consume the view returned by `output()`
before the next call reuses its storage. A host can handle
`Some(TransportExhausted)` directly when a block or a note deadline
exceeds the [clock's range](https://github.com/dowdiness/moondsp/blob/main/docs/decisions/0047-exact-playback-clocks.md).

`player.rejected_notes()` counts notes that could not sound in this run.
Pause, resume and the end of a song preserve the count. Playing from
the beginning resets it. A live host can keep playing the other notes.

For a one-shot recording of Mini text, `@score.Pattern`, or `@timeline.Timeline`, use
[`@render.audio`](../render/README.mbt.md). For a fixed number of
frames from the player's current position, see [`@render.capture`](../render/README.mbt.md#capture-a-running-performance).
