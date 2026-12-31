# The samples of a project

A manifest, usually `samples.json` beside the score, names the recordings that
the score can play. `load` reads their files with a function of yours, and gives
the catalog to read the score with.

```mbt check
///|
test "play the recordings of a project" {
  let manifest =
    #|{"samples": [{"name": "breath", "file": "breath.wav", "root": "A4"}]}
  let entries = @sample_files.parse_manifest(@utf8.encode(manifest))
  let files = {
    "breath.wav": @wav.encode(
      format=PcmI16,
      sample_rate=48000,
      channels=1,
      samples=Array::make(4800, 0.5),
    ),
  }
  let sounds = @sample_files.load(entries, path => files[path])
  let audio = @render.audio(@mini.compile("s(\"breath bd\")", catalog=sounds))
  assert_true(audio.samples.any(sample => sample != 0.0))
}
```

`root` is the pitch at which a recording plays unchanged. `channels` is
`"preserve"`, which is also meant without it, or `"mono"`. For one recording, a
manifest is not needed: see [your own recording](../render/README.mbt.md#play-your-own-recording).

`load` reads every file, also those that no score plays. A host that reads only
what a score needs, or gets it later, adds the names with
`catalog.declare_sample(name, root=)` and
[brings the waveforms itself](../player/README.mbt.md#choosing-the-samples-to-load).

`encode_manifest` writes the entries again. A manifest has at most 1 MiB. What is
wrong with one is in a `ManifestError`, whose text is meant for its author. A
`LoadError` names the sample whose file or name cannot be used.
