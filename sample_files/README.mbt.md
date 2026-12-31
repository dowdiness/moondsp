# The samples of a project

A manifest, usually `samples.json` beside the score, names the recordings that
the score can play. This package reads and writes it. It opens no file, so you
decide where the recordings come from.

```mbt check
///|
test "play a recording of your own" {
  let manifest =
    #|{"samples": [{"name": "breath", "file": "breath.wav", "root": "A4"}]}
  let entries = @sample_files.parse_manifest(@utf8.encode(manifest))
  // Here `file` would be read from `entry.file.0`.
  let file = @wav.encode(
    format=PcmI16,
    sample_rate=48000,
    channels=1,
    samples=Array::make(4800, 0.5),
  )
  let sounds = @presets.standard()
  let rate = @moondsp.SampleRate(48000)
  let store = @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(@presets.DEFAULT_SAMPLE_MAX_FRAMES),
    capacity=ScalarCount(@presets.DEFAULT_STORE_SCALARS),
  )
  let mut catalog = sounds.catalog()
  for entry in entries {
    catalog = @sample_files.declare_sample(catalog, entry.name, entry.root)
    guard catalog.samples() is [.., sample] else { fail("no sample") }
    let (pcm, layout) = @pcm.decode(file, rate, channels=entry.channels)
    @presets.register_pcm(store, sample, pcm, layout~)
  }
  let context = @moondsp.DspContext(
    sample_rate=rate,
    block_size=128,
    samples=store,
  )
  let player = @player.Player(context, sounds, catalog~)
  // The score is read with the same catalog, which has the new name.
  player.compile(@mini.compile("s(\"breath ~\")", catalog~)).start()
  let audio = @render.capture(player, Cycles(1))
  assert_true(audio.samples.any(sample => sample != 0.0))
}
```

This store has only your recordings. A score that also plays a drum or a
built-in recording needs those loaded too: `@presets.load_generated` makes the
drums, and `@recordings.file` has the files of the recordings.

`root` is the pitch at which a recording plays unchanged. `channels` is
`"preserve"`, which is also meant without it, or `"mono"`.

`encode_manifest` writes the entries again. A manifest has at most 1 MiB. All
functions raise a `ManifestError`, whose text is meant for the author of the
manifest:

```mbt check
///|
test "a sample without a pitch" {
  let catalog = @presets.standard().catalog()
  try @sample_files.declare_sample(catalog, "breath", "loud") catch {
    error =>
      assert_eq("\{error}", "sample 'breath' needs a root note such as A4")
  } noraise {
    _ => fail("it was declared")
  }
}
```
