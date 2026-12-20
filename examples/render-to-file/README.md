# Render a score to a WAV file

This [MoonBit example](main.mbt) takes [Mini](../../docs/mini-notation.md)
text, an output path and an optional duration in milliseconds. It works on
the native and Wasm targets. The executable includes the standard sounds.

```sh
# A two-cycle song in out.wav
NEW_MOON_MOD=0 moon run examples/render-to-file --target native

# The first 1.5 seconds of a phrase
NEW_MOON_MOD=0 moon run examples/render-to-file --target wasm -- 'note("60 [64 67]")' loop.wav 1500

# One cycle of recorded piano
NEW_MOON_MOD=0 moon run examples/render-to-file --target native -- 'note("C4 E4 G4").s("piano_c4")' piano.wav
```

Without a duration, the [render API](../../render/README.mbt.md) plays
one cycle of a pattern or one pass of a song. The first command writes
a four-second, 48 kHz stereo 16-bit PCM file of 768,044 bytes.
Pass a longer duration to include releases after a finite song ends.

The two operations in an async host are

```moonbit
let audio = @render.audio(source)
@fs.write_binary(output, audio.wav())
```

`@fs` refers to `moonbitlang/core/async/fs`. See [moon.pkg](moon.pkg)
for the imports. Catch `@render.RenderError` for score and render
diagnostics. The file write and WAV encoding can fail separately.
