# Playing a score

A `Player` owns the clock, voice pools and stereo output for one performance.
Create it once for the host's sample rate and block size. Pass
[`@sounds.standard()`](../sounds/) for the browser's instruments or provide
your own `Sounds`.

```mbt check
///|
pub fn start_loop(sounds : @player.Sounds) -> @player.Player raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let player = @player.Player(ctx, sounds)
  let cue = player.compile("bpm(120); note(\"C4 E4 G4\")")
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
A `CompileError` leaves the current
performance intact. A successful `Cue` belongs to this player and exposes
the score's layout and selection targets through `cue.score().info`.
Use `cue.start()` to play from zero or `cue.replace()` to continue at the
next unrendered sample. A change of arrangement can require a restart.

Call `process()` once per block, or `process(up_to=64)` to stop after
at most 64 frames. Consume the view returned by `output()`
before the next call reuses its storage. A host can handle
`Some(TransportExhausted)` directly when a block or a note deadline
exceeds the [clock's range](../docs/decisions/0047-exact-playback-clocks.md).

`player.rejected_notes()` counts notes that could not sound in this run.
Pause, resume and the end of a song preserve the count. Playing from
the beginning resets it. A live host can keep playing the other notes.

For MoonBit patterns with custom callbacks, use
[`OfflineRenderer`](../scheduler/README.mbt.md). For a fixed number of
frames from a compiled cue, see [rendering to a file](../docs/audio-codec.md#rendering-a-score-to-a-file-render).
