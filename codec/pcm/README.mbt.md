# Recordings as PCM

`decode` reads the bytes of a WAV or FLAC file and gives samples at the rate
that you play at. It allocates and takes time, so call it before you play and
never on the audio thread.

```mbt check
///|
test "a stereo file at the rate of the player" {
  let file = @wav.encode(format=IeeeF32, sample_rate=24000, channels=2, samples=[
    0.5, -0.5, 0.5, -0.5, 0.5, -0.5,
  ])
  let rate = @dsp.SampleRate(48000)
  let { values: samples, layout, } = @pcm.decode(file, rate)
  // Left and right in turn, twice as many frames as in the file.
  assert_true(layout is Stereo)
  assert_eq(samples.length(), 12)
  let { values: mono, layout, } = @pcm.decode(file, rate, channels=Mono)
  assert_true(layout is Mono)
  assert_eq(mono.length(), 6)
}
```

A file has one or two channels. `channels=Mono` takes their mean. With
`max_frames`, a recording that is longer at the new rate raises `TooManyFrames`.
A file may have 32 MiB and 8,388,608 samples, counted over its channels.

A `DecodeError` says what is wrong with the file:

```mbt check
///|
test "a file that is no recording" {
  try @pcm.decode(b"{}  not a recording", @dsp.SampleRate(48000)) catch {
    error => assert_eq("\{error}", "expected WAV or FLAC")
  } noraise {
    _ => fail("it was read")
  }
}
```

To play the samples in a score, see [the samples of a project](../../sample_files/README.mbt.md).
