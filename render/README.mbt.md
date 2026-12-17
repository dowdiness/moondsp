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
